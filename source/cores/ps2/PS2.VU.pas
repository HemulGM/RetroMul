unit PS2.VU;

// Vector units: the VU core shared by VU0 and VU1 (FMAC upper instructions,
// lower integer/load-store/branch/flag/EFU instructions, Q and P with their
// latencies, MAC/status/clip flags), micro-mode execution of 64-bit
// instruction pairs up to the E bit, VU0 as EE coprocessor 2 (macro mode,
// VCALLMS/VCALLMSR, control registers) and XGKICK to GIF PATH1 from VU1.
// Floats follow the PS2 rules of the FPU (no infinity/NaN, exponent 255 is a
// number, round toward zero, denormals as zero).
// References: VU User's Manual (PS2 Linux Kit), ps2tek.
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

interface

uses
  System.SysUtils, System.Math, System.Generics.Collections, Core.Snapshots,
  PS2.Types, PS2.EE.CPU, PS2.VU.Float, HW.JIT, PS2.VU1Domain, PS2.VU.DiamondPlan;

const
  // VU1's straight-line block cap (VU0 keeps 32 in FindBlock). Retained
  // vector values and entry guards are amortized over a longer run.
  PS2VUBlockPairs = 128;
  // The AVX-512 affine planner uses three fixed 48-pair slices.
  PS2VUPlanPairs = 48;
  PS2VULoopBodies = 3;
  // An entry is compiled (or its compiled version reused) the second time
  // a run starts a block there: re-uploaded microcode starts cold again.
  PS2VUCompileHeat = 2;
  // Compiled blocks a JIT generation holds at most (their code guards' slots).
  PS2VUMaxBlocks = 16384;
  // Code memory of a core's compiled blocks (VU0, VU1). When it is full all
  // of it is dropped and made again as it is needed: it should hold every
  // block of the programs a game goes through (VU1: tens of MiB in games
  // that upload many).
  PS2VUCodeBytes: array[0..1] of NativeInt = (32 * 1024 * 1024, 64 * 1024 * 1024);

var
  // A blocked VU0 program's known spin loop takes its turns' cycles without
  // running them (TPS2VU0.SpinKnown; tests compare both ways).
  SpinSkips: Boolean = True;
  // XGKICK payload spans at once; tests compare with one quadword at a time.
  PS2VUKickRuns: Boolean = True;

type
  TPS2VFArray = array[0..31] of TPS2Reg128;

  PPS2VFArray = ^TPS2VFArray;

  TPS2VIArray = array[0..31] of Cardinal;

  PPS2VIArray = ^TPS2VIArray;

  // An XGKICK packet as the GIF took it (Data) from VU memory at Address.
  TPS2VUKick = procedure(Address: Cardinal; Data: PByte) of object;

  TPS2VUState = record
    ACC: TPS2Reg128;
    Q, P, I, R: Cardinal;
    Status, MAC, Clip: Cardinal;
    TPC: Cardinal;
    // Pending Q/P results and the pairs until they land.
    PendingQ, PendingP: Cardinal;
    QDelay, PDelay: Integer;
    Running: Boolean;
    // Branch in flight (taken after the next pair) and E bit seen.
    BranchPending, EndPending: Boolean;
    BranchTarget: Cardinal;
    Cycles: Int64;
    // Clip flag as FC* instructions see it: CLIP results land four cycles
    // after issue (FMAC latency); queued until then.
    ClipBase: Cardinal;
    ClipQValue: array[0..3] of Cardinal;
    ClipQReady: array[0..3] of Int64;
    ClipQCount: Integer;
    // MAC and status flags as FM*/FS* instructions see them, the same way.
    MACBase, StatusBase: Cardinal;
    FlagQMAC, FlagQStatus: array[0..3] of Cardinal;
    FlagQReady: array[0..3] of Int64;
    FlagQCount: Integer;
    // A started program runs at once; the VU counts as busy until this EE
    // cycle: its start plus the cycles it took (VUs run at the EE clock).
    BusyUntil: Int64;
  end;

  PPS2VUState = ^TPS2VUState;

  // The VF registers an instruction writes and reads, with field masks.
  TPS2VURegUse = record
    Dest, S1, S2: Integer;
    DestMask, M1, M2: Cardinal;
  end;

  // A pair decoded once: its words (it is decoded again when they differ),
  // the registers its halves read and write (none for the lower half of an
  // I-bit pair) and whether its upper op sets the MAC and status flags.
  TPS2VUPair = record
    Lower, Upper: Cardinal;
    Valid, SetsFlags, NativeCandidate: Boolean;
    // A block was compiled from here since the code memory was last dropped
    // (kept when the pair is decoded again: see TPS2VUCore.Run).
    Entry: Boolean;
    VIWrite: Integer;
    U, L: TPS2VURegUse;
    Native: Pointer;
    Heat: Integer;
    // A scheduled run with flag reads entered here with incoming queues it
    // was not compiled for: those it was compiled for (flag queue offsets
    // in bits 0..3, clip queue's in 4..7; bit 8: noted), for the next.
    QueueHint: Integer;
  end;

  PPS2VUPair = ^TPS2VUPair;

  TPS2VUStagedMaddKind = (smNone, smIntermediate, smAccumulator, smResult, smNumerical, smFlagsOnly);
  TPS2VUBranchTarget = (vbtPending, vbtLocal, vbtDirect);

  TPS2VULoopReadSpan = record
    Reg, First, Count: Integer;
  end;
  PPS2VULoopReadSpan = ^TPS2VULoopReadSpan;

  TPS2VULoopWriteSpan = record
    Reg, First, Last: Integer;
  end;

  TPS2VUWideLoopInput = record
    Reg, Span, Offset: Integer;
  end;

  TPS2VULoopStoreRun = record
    First, Span: Byte;
    ByteOffset, Bytes: Integer;
  end;

  TPS2VULoopReadyWrite = record
    Reg, Field: Byte;
    Offset: Integer;
  end;

  TPS2VUWideFinalFlag = record
    Term, Slot, Ready: Integer;
  end;

  TPS2VUWideFinalPlan = record
    Valid: Boolean;
    Flags: array[0..3] of TPS2VUWideFinalFlag;
    LoadReg, BranchReg: Integer;
    LoadOffset, BranchOffset: Word;
  end;

  TPS2VUIndependentLoopPlan = class
  public
    HeadPC, TailPC: Cardinal;
    PairCount, BodyCount, TurnCycles, CounterReg, CounterStep: Integer;
    CounterBeforeBranch: Boolean;
    VIDelta: array[0..15] of Integer;
    VIChanges: array[0..15] of Byte;
    VIChangeCount: Integer;
    LiveVFFirst, LiveVFLength: array[0..15] of Byte;
    LiveVFSpanCount, LiveVFCount: Integer;
    Carried: array[0..15] of Byte;
    CarriedCount, ReadCount, ReadQuads: Integer;
    Reads: array[0..2] of TPS2VULoopReadSpan;
    WriteSpanCount, WriteCount: Integer;
    Writes: array[0..2] of TPS2VULoopWriteSpan;
    WriteSpans: array[0..19] of Byte;
    WriteOffsets: array[0..19] of Integer;
    WriteRunCount: Integer;
    LinearStores: Boolean;
    WriteRuns: array[0..19] of TPS2VULoopStoreRun;
    Words: array[0..PS2VUPlanPairs * PS2VULoopBodies * 2 - 1] of Cardinal;
    Memo: TObject;
    MemoDisabled: Boolean;
    WideTerms: TArray<TPS2VUWideLoopTerm>;
    WideFinal: TPS2VUWideFinalPlan;
    WideInputCount, WideImmediateCount: Integer;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    WideGatherCount: Integer;
    WideGather: array[0..31] of TPS2VUWideGatherInput;
{$ENDIF}
    WideInitialCount, WideResetCount: Integer;
    WideInitial, WideReset: array[0..72] of Byte;
    WideNeedsPrecision: Boolean;
    WideInputs: array[0..15] of TPS2VUWideLoopInput;
    WideCarryInputs: array[0..15] of Byte;
    WideOutputs: array[0..19] of Byte;
    WideImmediate: array[0..3] of TPS2VUWideVF;
    FinalLoadSource, FinalBranchSource, FinalReadyCount: Integer;
    FinalKeyRegCount, FinalWrittenCount: Integer;
    WholeMemorySafe: Boolean;
    FinalKeyRegs, FinalWrittenRegs, FinalWrittenMasks: array[0..30] of Byte;
    FinalReady: array[0..154] of TPS2VULoopReadyWrite;
    destructor Destroy; override;
  end;

  // Per Run call, shared by interpreted pairs and generated blocks. Nothing
  // here persists across calls or belongs in a save state.
  TPS2VURun = record
    Count, Limit: Integer;
    PC, Target: Cardinal;
    Pair: PPS2VUPair;
    Branching, Ending, Invalid, DrainPoll: Boolean;
    RangeMadd, RangeMaddCached: Pointer;
    RangeValid: Cardinal;
    CarryKnown, CarryValid: Cardinal;
    LoopPlan, LoopTailPlan: TPS2VUIndependentLoopPlan;
    LoopCut, LoopTailCount, LoopStartCount, LoopVisit: Integer;
    LoopBodyMask: Cardinal;
    StagedMaddValid: Boolean;
    LoopStartCycle: Int64;
    LoopSeen: Boolean;
    LoopExpectedVI: array[0..15] of Word;
    FinalMemoPlan: TPS2VUIndependentLoopPlan;
    FinalMemoIndex, FinalStartCount, FinalEndCount, FinalTrips: Integer;
    FinalStartCycle, FinalFastBefore: Int64;
    FinalWriteFirst: array[0..2] of Integer;
    StagedVertex: PPS2Reg128;
  end;

  PPS2VURun = ^TPS2VURun;

  // Uploaded programs repeatedly reuse addresses. Retain block versions in
  // the bounded code arena; a hash only selects candidates, all words and
  // the entry address must match before reusing one.
  TPS2VUCompiledBlock = record
    PC: Cardinal;
    PairCount, Next: Integer;
    Words: array[0..PS2VUBlockPairs * 2 - 1] of Cardinal;
    EarlyReads: Cardinal;
    InputOffset: Word;
    Native, Body, FastEntry: Pointer;
    Hash: UInt64;
  end;

  PPS2VUCompiledBlock = ^TPS2VUCompiledBlock;

  TPS2VUFastPlan = record
    FirstDivide: Integer;
    Issue: array[0..PS2VUBlockPairs - 1] of Integer;
    // First external read's issue time and last internal write's issue time.
    ReadAt, WriteAt: array[0..31, 0..3] of Integer;
    WriteAny: array[0..31] of Integer;
  end;

  TPS2VURegionKey = record
    Peer: Pointer;
    Hash: UInt64;
    Target: Cardinal;
    Count: Integer;
  end;

  PPS2VURegionKey = ^TPS2VURegionKey;

  TPS2VURegionPlan = record
    Split, Arm: Integer;
    Target: Cardinal;
    Head, Tail: TPS2VUFastPlan;
    Decoded: array[0..PS2VUBlockPairs - 1] of TPS2VUPair;
  end;

  PPS2VURegionPlan = ^TPS2VURegionPlan;

  // Host-only block cache. Keep optional compilation data out of the VU's
  // live register/queue object; no extra object for cores without regions.
  TPS2VUFastEntry = record
    Body, Entry: Pointer;
    Generation: SmallInt;
    InputOffset: Word;
    CodeGen: Cardinal;
    MinBudget: Integer;
    EarlyReads: Cardinal;
  end;
  PPS2VUFastEntry = ^TPS2VUFastEntry;

  TPS2VUFastExit = record
    Pending: Cardinal;
    Chain, Done: TJitLabel;
    Inputs: PByte;
  end;
  PPS2VUFastExit = ^TPS2VUFastExit;

  TPS2VUMixedNumericalRegion = record
    Count, PairCount, ImmediateCount: Integer;
    Written, ACCMask: Cardinal;
    NeedsPrecision: Boolean;
    Immediate: array[0..3] of TPS2Reg128;
    Terms: array[0..PS2VUBlockPairs - 1] of TPS2VUWideLoopTerm;
    WavePlan: TPS2VUNumericalWavePlan;
  end;
  PPS2VUMixedNumericalRegion = ^TPS2VUMixedNumericalRegion;


  TPS2VUVertexInputKind = (viUnused, viRegister, viAccumulator, viMatrixResult, viMatrixACC, viPreviousQ, viQuotient, viZeroAdd);

  TPS2VUVertexInput = packed record
    Kind: TPS2VUVertexInputKind;
    Index: Byte;
  end;

  TPS2VUVertexStage = record
    Count, OutputCount, StickyPrefix: Integer;
    Inputs: array[0..37] of TPS2VUVertexInput;
    Outputs: array[0..PS2VUBlockPairs - 1] of Byte;
    BatchValid: Boolean;
    Batch: TPS2VUVertexSources;
    Terms: array[0..PS2VUBlockPairs - 1] of TPS2VUWideLoopTerm;
    WavePlan: TPS2VUNumericalWavePlan;
  end;
  PPS2VUVertexStage = ^TPS2VUVertexStage;

  TPS2VUMatrixStage = record
    Matrix: PPS2VUParallelMaddRegion;
    Vertex: PPS2VUVertexStage;
    Numerator: PCardinal;
    Divisors: array[0..3] of PCardinal;
    Inputs: Cardinal;
  end;
  PPS2VUMatrixStage = ^TPS2VUMatrixStage;

  TPS2VUPostIncrement = (vpiNone, vpiFirst, vpiMiddle, vpiLast, vpiLinear, vpiLinearLoad, vpiExtraStore);

  TPS2VUTransfer = record
    Offset: Integer;
    Deferred: Boolean;
    Kept: TPS2VUPostIncrement;
    VertexBase, GroupFlags, ForwardQuad: Boolean;
    RandomStep: Byte;
    PriorQuotient: ShortInt; // 0: ordinary DIV, -1: deferred, positive: staged Q to land
  end;

  TPS2VUBlockCache = class(TDictionary<UInt64, Integer>)
  public
    Hints: TDictionary<UInt64, Integer>;
    Regions: TArray<TPS2VURegionKey>;
    RestoredDeadline: Int64;
    FastEntries: TArray<TPS2VUFastEntry>;
    EmitFastEntry: Pointer;
    RangeMadd: Boolean;
    DynamicMaddMask: Cardinal;
    EmitTransfer: TPS2VUTransfer;
    PinZero, PollMadd: Boolean;
    MaddRegions: TArray<PPS2VUMaddRegion>;
    ParallelMaddRegions: TArray<PPS2VUParallelMaddRegion>;
    LoadedMaddRegions: TArray<PPS2VULoadedMaddRegion>;
    ParallelMulRegions: TArray<PPS2VUParallelMulRegion>;
    NumericalRegions: TArray<PPS2VUMixedNumericalRegion>;
    VertexStages: TArray<PPS2VUVertexStage>;
    MatrixStages: TArray<PPS2VUMatrixStage>;
    LoopPlans: TArray<TPS2VUIndependentLoopPlan>;
    MaddRegionScratch: array[0..47] of TPS2Reg128;
    StagedMadd: TPS2VUParallelMaddStage;
    StagedQuotients: array[0..3] of Cardinal;
    StagedQuotientValid: Boolean;
    StagedRandom: Cardinal;
    StagedVertex: array[0..PS2VUBlockPairs - 1] of TPS2Reg128;
    StagedVertexFlags: array[0..PS2VUBlockPairs - 1] of Cardinal;
    function KeepMaddRegion(const Plan: TPS2VUMaddRegion): PPS2VUMaddRegion;
    function KeepParallelMaddRegion(const Plan: TPS2VUParallelMaddRegion): PPS2VUParallelMaddRegion;
    function KeepLoadedMaddRegion(const Plan: TPS2VULoadedMaddRegion): PPS2VULoadedMaddRegion;
    function KeepParallelMulRegion(const Plan: TPS2VUParallelMulRegion): PPS2VUParallelMulRegion;
    function KeepNumericalRegion(const Plan: TPS2VUMixedNumericalRegion): PPS2VUMixedNumericalRegion;
    function KeepVertexStage(const Plan: TPS2VUVertexStage): PPS2VUVertexStage;
    function KeepMatrixStage(const Plan: TPS2VUMatrixStage): PPS2VUMatrixStage;
    procedure ClearMaddRegions;
  end;

  TPS2VUMacroCode = record
    Op: Cardinal;
    Code: Pointer;
  end;

  PPS2VUMacroCode = ^TPS2VUMacroCode;

  TPS2VUMacroBatch = record
    Code, Core: Pointer;
    Keeping: Boolean;
  end;
  PPS2VUMacroBatch = ^TPS2VUMacroBatch;

  TPS2VUFlagEvent = record
    Ready: Int64;
    MAC, Status: Cardinal;
  end;

  // A core between programs, kept to go back to (with the counts
  // measurements read).
  TPS2VUCoreSaved = record
    S: TPS2VUState;
    LoadReg, BranchReg: Integer;
    LoadOld, BranchOld, ClipVisible, JitClip, JitClipSet, JitLazyMAC: Cardinal;
    KickPending: Boolean;
    KickAddress: Cardinal;
    KickStart: Int64;
    KickCount, KickNextTag, KickEnd: Integer;
    KickBuf: TArray<TPS2Reg128>;
    Ready: array[0..31, 0..3] of Int64;
    ReadyAny: array[0..31] of Int64;
    Executed, JitRuns: Int64;
  end;

  TPS2VUCore = class
  private
    FIndex: Integer;
    FVF: PPS2VFArray;
    FVI: PPS2VIArray;
    FCode, FData: PByte;
    FCodeMask, FDataMask: Cardinal;
    FOnKick: TPS2VUKick;
    // A VI register the current pair's integer unit writes and its value
    // before; an unstalled branch in the next pair sees that older value
    // (FBranchReg, FBranchOld). A stall completes the write. -1: none.
    FLoadReg, FBranchReg: Integer;
    FLoadOld, FBranchOld: Cardinal;
    // XGKICK in progress: the GIF takes quadword K of the packet at
    // FKickStart + 2K (VU cycles; FKickStart includes the latency), into
    // FKickBuf; FKickNextTag is the next GIF tag's position, FKickEnd the
    // packet's length once its EOP tag is in (-1 before).
    FKickPending: Boolean;
    FKickAddress: Cardinal;
    FKickStart: Int64;
    FKickDue: Int64; // Next quadword's issue time, derived on restore.
    FKickCount, FKickNextTag, FKickEnd: Integer;
    FKickBuf: array of TPS2Reg128;
    // The clip flag the current pair's FC* instructions see.
    FClipVisible: Cardinal;
    // Cycle from which each VF register field (x..w) holds its pending result.
    FReady: array[0..31, 0..3] of Int64;
    // The latest of a register's four (nothing pending once S.Cycles reaches it).
    FReadyAny: array[0..31] of Int64;
    // Results of the current pair (written after both halves ran).
    FUpperReg, FLowerReg: Integer;
    FUpperValue, FLowerValue: TPS2Reg128;
    FUpperMask, FLowerMask: Cardinal;
    FPairs: array of TPS2VUPair;
    // Entry after the common native prologue, for guarded block chaining.
    FBodies: TArray<Pointer>;
    FBlockMap: TPS2VUBlockCache;
    FBlocks: TArray<TPS2VUCompiledBlock>;
    FBlockCount: Integer;
    FJit: TJitAsm;
    FUseJit: Boolean;
    FJitRuns: Int64;
    FJitBlocks: Int64;
    FJitCompiles, FJitResets, FJitCacheHits: Int64;
    // Temporary operands/results of generated arithmetic (not guest state).
    FJitOperand, FJitProduct: TPS2Reg128;
    FJitFlags, FJitProductFlags: Cardinal;
    // All ones in x, y and z, zero in w (the outer product's operand lanes).
    FLanesXYZ: TPS2Reg128;
    // The register-math routines generated code calls, for the host rounding
    // of the current Run (FMathMode).
    FMath: array[TPS2RegisterMath] of Pointer;
    FMathMode: TRoundingMode;
    // Runs between HoldMath(True) and HoldMath(False) take FMathMode as it is.
    FMathHeld: Integer;
    FJitClip: Cardinal;
    // The value of a scheduled run's last FCSET so far.
    FJitClipSet: Cardinal;
    // Compiled macro operations by opcode (MacroNative; nil: none yet).
    FMacroCode: array[0..1023] of TPS2VUMacroCode;
    FMacroMap: TDictionary<Cardinal, Pointer>;
    FMacroJit: TJitAsm;
    // FMath is for the host rounding the EE keeps while it runs (TPS2VU0).
    FMacroMathKnown: Boolean;
    FJitEvents: array[0..PS2VUBlockPairs - 1] of TPS2VUFlagEvent;
    // CLIP results of a scheduled run (their clip flags and when they land),
    // replayed into the queue by FinishFastFlags; FEmitClipSlot: the one the
    // pair being written makes (-1: not a scheduled run), issued at
    // FEmitClipIssue cycles into it.
    FJitClipEvents: array[0..PS2VUBlockPairs - 1] of record
      Value: Cardinal;
      Ready: Int64;
    end;
    FJitClipCount: Integer;
    FEmitClipSlot, FEmitClipIssue: Integer;
    // The address of the pair a scheduled run is writing (-1: none), which
    // its branches take as a constant.
    FEmitPC: Integer;
    // Where that pair's flag reads find the MAC, status and clip flags they
    // see (offsets in Self; -1: the general path's own fields).
    FEmitMACSrc, FEmitStatusSrc, FEmitClipSrc: Integer;
    // In a scheduled run: the MAC flags of the events nothing reads (their
    // status is not worked out), OR-ed; FEmitLazyFlags: the pair being
    // written makes such an event; FLazyPending: FJitLazyMAC may hold some
    // (see EmitLazyFlush).
    FJitLazyMAC: Cardinal;
    FEmitLazyFlags, FLazyPending, FEmitStickyPoll: Boolean;
    FJitFastPairs: Int64;
    // Code-generation state only. Volatile vector results survive a lower
    // half only when that half has no helper call and data cannot alias us.
    FVectorMemorySafe, FEmitVectorResult, FAllowVectorResult: Boolean;
    // The pair's lower half wrote its VF result itself (EmitLowerStore).
    FLowerDirect: Boolean;
    // Scheduled pairs only. The previous full VF result is still in jv0.
    FForwardVF, FReplaceVF: Integer;
    // In a scheduled run being written: the VF registers (32: ACC) kept
    // vector registers hold copies of (FKeptReg[slot], FKeptSlot[reg]; -1:
    // none), FKeepCount slots (0: none kept); see KeepStart.
    FKeepCount, FKeepClock: Integer;
    FKeptReg, FKeptUse: array[0..15] of Integer;
    FKeptSlot: array[0..32] of Integer;
    FJitVectorOps: Int64;
    // Scheduled runs compiled to go round again within their code, and the
    // turns taken so (diagnostics).
    FJitSelfLoops, FJitLoopTurns: Int64;
    // Code memory's generation (NoteCodeWritten), and each compiled block's
    // as its code guards last found its pairs there (by block index): a
    // scheduled run compares its words with the code only after a change.
    FCodeGen: Cardinal;
    FBlockGens: TArray<Cardinal>;
    procedure ProfileMark(const Name: string);
    function FindBlock(PC: Cardinal; out Block: TPS2VUCompiledBlock; out Hash: UInt64): Pointer;
    function CachedBlock(PC: Cardinal): Pointer;
    procedure ClearBody(Slot: Cardinal); inline;
    procedure PublishBody(const Block: TPS2VUCompiledBlock; Index: Integer);
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    procedure EmitFastSuccessor(const Block: TPS2VUCompiledBlock; Pending: Cardinal; Recheck: Boolean; Chain, Done: TJitLabel);
{$ELSE}
    function FastSuccessor(Run: PPS2VURun): Pointer;
{$ENDIF}
    function CompileBlock(PC: Cardinal): Pointer;
    procedure EmitPair(const P: TPS2VUPair; ReuseAddress: Boolean = False; AddressReg: TJitReg = jrT3);
    function EmitUpper(Op: Cardinal): Boolean;
    function EmitRegisterSelect(Op: Cardinal): Boolean;
    function EmitScalarUpper(Op: Cardinal): Boolean;
    function EmitRegisterUpper(Op: Cardinal): Boolean;
    procedure EmitRegisterFlags(Mask: Cardinal; Prepared: TJitLabel);
    procedure EmitRegisterMAC;
    function EmitLower(Op: Cardinal): Boolean;
    function CanIndexedQuadword(Mask: Cardinal): Boolean;
    function RetainedIndexedStore(const P: TPS2VUPair): Boolean;
    procedure EmitIndexedQuadword(Reg, Base, Disp: Integer; Store, Increment: Boolean);
    procedure EmitLowerStore(Ft: Integer; Mask: Cardinal; const Src: TJitOp; Rotate: Boolean);
    procedure EmitFrameZero;
    procedure KeepStart(Count: Integer);
    procedure KeepStableOnly;
    procedure KeepForget(Reg: Integer);
    function KeepSlot(Reg: Integer): Integer;
    function VFOperand(Reg: Integer): TJitOp;
    procedure EmitLoadVF(Dst: TJitVector; Reg: Integer);
    procedure EmitStoreVF(Reg: Integer; Src: TJitVector; Lanes: Byte);
    procedure EmitFlags(Mask: Cardinal);
    procedure EmitStatus;
    procedure EmitMACGroups;
    procedure EmitLazyMAC;
    procedure EmitLazyFlush;
    procedure EmitPrepare(const P: TPS2VUPair);
    procedure EmitFinish(const P: TPS2VUPair);
    procedure EmitCommit(const P: TPS2VUPair);
    procedure EmitVIHistory(const P: TPS2VUPair);
    function PlanFast(const Block: TPS2VUCompiledBlock; out Plan: TPS2VUFastPlan; Pairs: PPS2VUPair = nil): Boolean;
    function RunLoadedMaddRegion(Plan: PPS2VULoadedMaddRegion): NativeUInt;
    procedure PrepareMaddRangeInputs(Run: PPS2VURun; Inputs: Cardinal);
    procedure EmitFast(const Block: TPS2VUCompiledBlock; const Plan: TPS2VUFastPlan; Slow, Stall, Stale, Chain: TJitLabel;
      Region: PPS2VURegionPlan = nil; Loop: TPS2VUIndependentLoopPlan = nil; FastExit: PPS2VUFastExit = nil;
      Prefix: Boolean = False; Poll: PPS2VUPair = nil);
    procedure EmitGeneral(PC: Cardinal; Done, Stale: TJitLabel);
    procedure NoteQueues(PC: Cardinal; Queues, BlockIndex: Integer);
    procedure ResetJit;
    function MacroNative(Op: Cardinal): Boolean;
    function MacroCode(Op: Cardinal): Pointer;
    function CompileMacro(Op: Cardinal): Pointer;
    procedure FinishFastFlags(Count: Integer; LastIssue, ClipLast: Int64);
    procedure DrainClip(Cycle: Int64);
    procedure PreparePair(var Run: TPS2VURun); inline;
    procedure FinishPair(var Run: TPS2VURun); inline;
    procedure InterpretPair(var Context: TPS2VURun; PC: Cardinal; Pair: PPS2VUPair);
    function DecodedPair(PC, LowerOp, UpperOp: Cardinal): PPS2VUPair; inline;
    procedure DecodePair(var P: TPS2VUPair; LowerOp, UpperOp: Cardinal);
    procedure UpperRegs(Op: Cardinal; out R: TPS2VURegUse);
    procedure LowerRegs(Op: Cardinal; out R: TPS2VURegUse);
    function ReadyAt(Reg: Integer; Mask: Cardinal): Int64;
    function HazardStall(const P: TPS2VUPair): Integer;
    procedure NoteWrites(const P: TPS2VUPair);
    procedure AdvanceCycles(N: Integer);
    function UpperSetsFlags(Op: Cardinal): Boolean;
    procedure SetFlags(const R: TPS2Reg128; Dest: Cardinal; Flags: Cardinal);
    procedure Upper(Op: Cardinal; Micro: Boolean);
    procedure Lower(Op: Cardinal);
    procedure LowerSpecial(Op: Cardinal);
    procedure CommitVF(Reg: Integer; const V: TPS2Reg128; Dest: Cardinal);
    function DataAddress(Base: Cardinal): PPS2Reg128; inline;
    procedure StartKick(Address: Cardinal);
    procedure TakeKick(All: Boolean);
    procedure CompleteKick;
  public
    S: TPS2VUState;
    // Micro instructions executed (diagnostics).
    Executed: Int64;
    // Counts what may change the state (Reset, Start, Run, Macro, a
    // snapshot): VU0's probes (TPS2VU0) know nothing changed while it stays.
    Touched: UInt64;
    // Diagnostics: the last pairs of a run that hit its limit.
    LoopTrace: array[0..63] of Cardinal;
    // Diagnostics: when assigned, the PC and VI1-15 before each of the first
    // pairs of the current run (16 words per pair).
    RunTrace: TArray<Word>;
    RunTraceCount: Integer;
    // Optional host-profiler symbols for generated code (compile time only).
    JitProfile: TProc<Pointer, string>;
    // Diagnostics: called as RunProgram runs a started program (captures).
    OnRunProgram: TProc;
  private
    // The incoming flag queues a dropped version of a block met (as
    // TPS2VUPair.QueueHint), by the block's hash: for its next version.
    // (The last field: the others stay where they are, see VectorOffsets.)
    FFastGate: NativeUInt;
    // Optional combined-call MADD/MSUB routines for the current rounding.
    // Host-only fields go last, preserving S.ACC's cache-line placement.
    FAccMath: array[Boolean] of Pointer;
    FLoopMemoPlans: array[0..3] of TPS2VUIndependentLoopPlan;
    FLoopInside, FLoopMemoModel: Boolean;
    FMacroBatchJit: TJitAsm;
    FMacroBatches: TDictionary<string, PPS2VUMacroBatch>;
    FEmitMacroFlags: Boolean;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    FEmitMacroPrefix: Boolean;
{$ENDIF}
    FAccMathCached: array[Boolean] of Pointer;
    FKeepDirty: Cardinal;
    FKeepWriteBack: Boolean;
    FEmitStageKind: TPS2VUStagedMaddKind;
    FEmitStageGroup: Integer;
    FEmitStageQuotient: Byte;
    FEmitPrepared: Boolean;
    FEmitBranchTarget: TPS2VUBranchTarget;
    FEmitBranchVI: ShortInt;
    FEmitPriorQ: Integer;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
    FTouched: array[0..1023] of Byte;
{$ENDIF}
    FReuse: TObject;
    FPacketSink, FPostOnly: Boolean;
    FReusedPairs: Int64;
    FEmitRZ: Boolean;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
    FSavedControl: Cardinal;
    FPacketFence: Int64;
    FPacketBase: Cardinal;
    FPollMadd: Pointer;
    procedure UpdatePacketFence; inline;
{$ENDIF}
    procedure SetOnKick(Handler: TPS2VUKick);
    procedure SetPacketSink(Handler: TPS2VUKick);
    procedure EmitDataAddress(Target: TJitReg; const Data: TJitOp);
    procedure PrepareMatrixStage(Run: PPS2VURun; Plan: PPS2VUMatrixStage);
    function StageAddress(Value: Pointer): TJitOp;
    function PlanVertexBatch(const Vertex: TPS2VUVertexStage; out Batch: TPS2VUVertexSources): Boolean;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    procedure PrepareVertexStage(Run: PPS2VURun; Plan: PPS2VUVertexStage);
{$ENDIF}
    function PrepareMixedNumerical(Plan: PPS2VUMixedNumericalRegion): NativeUInt;
    procedure KeepFlushSlot(Slot: Integer);
    procedure KeepFlushRegister(Reg: Integer);
    procedure KeepFlush(Registers: UInt64 = $1FFFFFFFF);
    function VectorWriteBackPair(const P: TPS2VUPair): Boolean;
    procedure EmitMacroOperation(Op: Cardinal);
    function MacroBatchCode(const Ops: array of Cardinal; out Count: Integer): PPS2VUMacroBatch;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    function PlanIndependentLoop(HeadPC: Cardinal): TPS2VUIndependentLoopPlan;
    procedure PlanWideLoop(Loop: TPS2VUIndependentLoopPlan);
{$ENDIF}
    function FindIndependentLoop(const Block: TPS2VUCompiledBlock): TPS2VUIndependentLoopPlan;
    function TryLoopMemo(Run: PPS2VURun; Loop: TPS2VUIndependentLoopPlan): NativeUInt;
    procedure CompleteFinalMemo(Run: PPS2VURun; Loop: TPS2VUIndependentLoopPlan);
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    function ExecuteLoopSlice(Loop: TPS2VUIndependentLoopPlan; FromPair, Cut, Limit: Integer; out Invalid: Boolean): Integer;
{$ENDIF}
    function RunPairs(MaxPairs: Integer; DrainPoll: Boolean): Boolean;
    procedure RefreshFastGate; inline;
    function DiamondShape(const Head: TPS2VUCompiledBlock; out Shape: TDiamondPlan): Boolean;
    function EmitDiamond(const Head: TPS2VUCompiledBlock; const HP: TPS2VUFastPlan; const Shape: TDiamondPlan; Regular, Chain: TJitLabel): Boolean;
    function EmitRegion(const Head: TPS2VUCompiledBlock; const HP: TPS2VUFastPlan; Regular, Chain: TJitLabel; Arm: Integer; Decoded: PPS2VUPair): Boolean;
    function RegionPeer(Info: PPS2VURegionKey; Actual: Pointer): NativeUInt;
    function RegionHorizon(Run: PPS2VURun): NativeUInt;
  public
    constructor Create(Index: Integer; VF: PPS2VFArray; VI: PPS2VIArray; Code, Data: PByte; CodeSize, DataSize: Cardinal);
    destructor Destroy; override;
    // Experimental block compiler; the interpreter remains the reference.
    property UseJit: Boolean read FUseJit write FUseJit;
    property JitRuns: Int64 read FJitRuns;
    property JitBlocks: Int64 read FJitBlocks;
    property JitCompiles: Int64 read FJitCompiles;
    property JitResets: Int64 read FJitResets;
    property JitCacheHits: Int64 read FJitCacheHits;
    property JitFastPairs: Int64 read FJitFastPairs;
    property JitVectorOps: Int64 read FJitVectorOps;
    property JitSelfLoops: Int64 read FJitSelfLoops;
    property JitLoopTurns: Int64 read FJitLoopTurns;
    // Code memory was written (by anything but this core: the VIF, the EE,
    // a snapshot, a test). Compiled blocks look at their pairs again.
    procedure NoteCodeWritten; inline;
    // One contiguous span of VIF1 MPG words. False leaves the scalar path
    // responsible for the entire span (including checked overflow).
    function TryUploadMicroWords(Offset: Cardinal; Source: PCardinal; Count: Integer): Boolean;
    // Select the portable generator model before running a differential test.
    procedure CheckMath;
    procedure UseJitModel;
    procedure Reset;
    // A macro instruction (VU0 COP2, bit 25 set): True when it is one.
    function Macro(Op: Cardinal): Boolean;
    // Starts a micro program at Address (in 8-byte units times 8) and runs
    // it to its end (at most MaxPairs pairs; False when it is still running).
    procedure Start(Address: Cardinal);
    // VIF1 only, immediately after Start with deferred threaded GIF delivery.
    procedure RunVIFProgram(Now: Int64);
    function Run(MaxPairs: Integer): Boolean;
    function StraightPairs(StopTPC: Cardinal; Max: Integer): Integer;
    // Many runs under one host rounding (VU0's spin probes): the routines for
    // it chosen once (True), until False.
    procedure HoldMath(Held: Boolean);
    // Runs a started program to its end at EE cycle Now and keeps the VU
    // busy for the cycles it took (Unfinished: still running at the limit).
    procedure RunProgram(Now: Int64; MaxPairs: Integer);
    // The program is running or its busy window has not passed by Now.
    function Busy(Now: Int64): Boolean; inline;
    // Where the vectors generated code loads and stores whole lie in the
    // instance (diagnostics). S.ACC is kept on a 16-byte boundary: the
    // memory manager aligns instances so, and a 16-byte store across two
    // cache lines there cost a tenth of the speed. A field added before it
    // moves it: new fields go last (checked builds stop otherwise).
    function VectorOffsets: string;
    procedure SerializeState(State: TStateArchive);
    // Between programs: the state to go back to, and back to it (code
    // memory, which comes back with it, is looked at again).
    procedure SaveRun(out C: TPS2VUCoreSaved);
    procedure RestoreRun(const C: TPS2VUCoreSaved);
    property VF: PPS2VFArray read FVF;
    property VI: PPS2VIArray read FVI;
    property Data: PByte read FData;
    property Code: PByte read FCode;
    property OnKick: TPS2VUKick read FOnKick write SetOnKick;
    // Console-only sink. A threaded PATH1 post cannot inspect or mutate VU state.
    property PacketSink: TPS2VUKick write SetPacketSink;
    property ReusedPairs: Int64 read FReusedPairs;
  end;

  // Straight microcode up to and including the next four-pair wait.
  TVUPollPath = record
    PC: Cardinal;
    Pairs, Guard, Wait: Integer;
    Code: array[0..35] of UInt64;
  end;

  // VU0 as coprocessor 2 of the EE.
  TPS2VU0 = class(TEECop2)
  private
    FCore: TPS2VUCore;
    FVU1: TPS2VUCore;
    FVU1Domain: TPS2VU1Domain;
    FCMSAR1Start: TProc<Cardinal>;
    // The micro program spins waiting for the EE; FBlockVF/FBlockVI are the
    // registers then (it stays blocked while they stay so).
    FBlocked: Boolean;
    FBlockVF: array[0..31] of TPS2Reg128;
    FBlockVI: array[0..15] of Cardinal;
    // The loop it spins in, where Spins' turn came back to the same state
    // without touching memory or anything pending (SpinKnown): the turn's
    // pairs (addresses, then words), their count and cycles, the core's
    // state after it (cycle count aside) and whether it neither reads nor
    // writes a VF register (VF00 aside).
    FSpinValid, FSpinVFFree: Boolean;
    FSpinPairs: Integer;
    FSpinCycles: Int64;
    FSpinState: TPS2VUState;
    FSpinLoadReg, FSpinBranchReg: Integer;
    FSpinLoadOld, FSpinBranchOld: Cardinal;
    FSpinPC: array[0..63] of Cardinal;
    FSpinWords: array[0..127] of Cardinal;
    FSkippedTurns: Int64;
    // The last probe found the known loop with VF as blocked (skipping its
    // turns; VFWritten cleared then), and the core's Touched and Touches
    // then. While neither changed, only VI and the VF registers written
    // since can differ from then (the loop's code aside).
    FProbeKnown: Boolean;
    FProbeTouched, FTouches, FProbeTouches: UInt64;
    FPollPaths: array[0..15] of TVUPollPath;
    function LeavePoll(out Lead: Integer): Integer;
    procedure FinishPoll(Done, NextChunk: Integer);
    procedure NoteProbe;
    function SpinCodeSame: Boolean; inline;
    function KnownProbe: Boolean;
    procedure RunUntilBlocked;
    procedure RunUntilBlockedHeld;
    function PollTurn(StopTPC: Cardinal): Boolean;
    function Spins(NextChunk: Integer = 0): Boolean;
    procedure NoteSpin(Pairs: Integer; const Before: TPS2VUState; LoadReg, BranchReg: Integer; LoadOld, BranchOld: Cardinal);
    procedure RememberSpin(Pairs: Integer; Cycles: Int64; VFFree: Boolean);
    function SpinKnown: Boolean;
    procedure SkipSpin(Turns: Integer); inline;
    function Now: Int64; inline;
    function VU1Busy: Boolean;
    procedure ResetVU1;
  public
    // EE time, for the VUs' busy windows (VPU-STAT, CPCOND2).
    Clock: PInt64;
    constructor Create(Code, Data: PByte);
    destructor Destroy; override;
    procedure Reset; override;
    function ReadControl(Index: Integer): Cardinal; override;
    procedure WriteControl(Index: Integer; Value: Cardinal); override;
    function Execute(Op: Cardinal): Boolean; override;
    procedure Interlock; override;
    procedure Sync; override;
    function Condition: Boolean; override;
    procedure SerializeState(State: TStateArchive); override;
    procedure RunStarts; override;
    procedure RunEnds; override;
    function MacroRoutine(Op: Cardinal; out Target: Pointer; out Running: PBoolean): Pointer; override;
    function EmitIdleMacro(J: TJitAsm; Op: Cardinal; Arithmetic: Boolean; Slow: TJitLabel): Boolean; override;
    function MacroBatchRoutine(const Ops: array of Cardinal; out Count: Integer; out Target: Pointer; out Running: PBoolean): Pointer; override;
    function RunningFlag: PBoolean; override;
    function SyncVFPair: Boolean; override;
    function BeginVFTransfers: Boolean; override;
    procedure EndVFTransfers(Written, Last: Cardinal; Count: Integer); override;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    function VFTransferShadow: PPS2Reg128; override;
    procedure EmitVFChanges(J: TJitAsm; Count: Integer; Last: Cardinal); override;
{$ENDIF}
    property Core: TPS2VUCore read FCore;
    // Turns of known spin loops taken without running them (diagnostics).
    property SkippedTurns: Int64 read FSkippedTurns;
    property VU1: TPS2VUCore read FVU1 write FVU1;
    // VU1 belongs to this domain (reached inside it).
    property VU1Domain: TPS2VU1Domain read FVU1Domain write FVU1Domain;
    // CTC2 to CMSAR1 starts VU1.
    property OnStartVU1: TProc<Cardinal> read FCMSAR1Start write FCMSAR1Start;
  end;

  // VU1 with its own registers.
  TPS2VU1Saved = record
    VF: TPS2VFArray;
    VI: TPS2VIArray;
    Core: TPS2VUCoreSaved;
  end;

  TPS2VU1 = class
  private
    FVF: TPS2VFArray;
    FVI: TPS2VIArray;
    FCore: TPS2VUCore;
  public
    constructor Create(Code, Data: PByte);
    destructor Destroy; override;
    procedure Reset;
    procedure SerializeState(State: TStateArchive);
    procedure SaveDomain(out C: TPS2VU1Saved);
    procedure RestoreDomain(const C: TPS2VU1Saved);
    property Core: TPS2VUCore read FCore;
  end;

const
  VURegionEnabled = True;

implementation

uses
  HW.HostFPU;

const
  // dest bits: x = 8, y = 4, z = 2, w = 1 (instruction bits 24..21).
  DestX = 8;
  DestY = 4;
  DestZ = 2;
  DestW = 1;
  // VU cycles from an XGKICK to the GIF's first read of the packet: a store
  // to the packet in the next two pairs goes out with it, one in the third
  // pair does not.
  KickLatency = 3;

var
  // Four independent MAC nibbles reduced to the status Z/S/U/O bits. Kept
  // outside guest state; every possible 16-bit MAC value has an exact entry.
  MACGroups: array[0..65535] of Byte;

function VectorLaneMask(Mask: Cardinal): Cardinal; inline;
begin
  Result := ((Mask and 8) shr 3) or ((Mask and 4) shr 1) or ((Mask and 2) shl 1) or ((Mask and 1) shl 3);
end;

function FieldBit(K: Integer): Cardinal; inline;
begin
  // Field index 0..3 (x..w) to its dest bit.
  Result := Cardinal(8) shr K;
end;

// Operations with no callback and no read of the delayed flag queues.
// Boundaries (flag reads, division, EFU and XGKICK) retain the fully guarded
// per-pair path.
function FastPair(Lower, Upper: Cardinal): Boolean;
begin
  // (CLIP queues its flags as FMAC operations do: a scheduled run replays
  // them, FinishFastFlags.)
  // (Flag reads and FCSET but FSSET too: a scheduled run tracks the queues
  // they read, see TPS2VUQueueSim.)
  if (Upper and $80000000) <> 0 then
    Exit(True);
  if (Lower and $80000000) = 0 then
    Exit((Lower shr 25) in [$00, $01, $04, $05, $08, $09, $10..$14, $16..$18, $1A..$1C, $20, $21, $24, $25,
        $28, $29, $2C..$2F]);
  // (DIV/SQRT/RSQRT, WAITQ, the EFU ops and WAITP too: a scheduled run
  // follows Q and P through it.)
  if (Lower and $3F) < $3C then
    Exit((Lower and $3F) in [$30, $31, $32, $34, $35]);
  Result := (((Lower shr 4) and $7C) or (Lower and 3)) in
    [$30, $31, $34..$43, $64, $68, $69, $70..$7E];
end;

// DIV, SQRT and RSQRT share a non-pipelined unit. A second issue
// waits for the previous Q before either half of the pair reads it.
function DividerLatency(Lower, Upper: Cardinal): Integer; inline;
begin
  if (Upper and $80000000) <> 0 then
    Exit(0);
  case Lower and $FE0007FF of
    $800003BC, $800003BD:
      Result := 7;
    $800003BE:
      Result := 13;
  else
    Result := 0;
  end;
end;

// A pair whose lower op is DIV, SQRT or RSQRT (its upper one as FastPair
// allows): a scheduled run may end with one (EmitFast lands the older Q
// first and leaves the new one pending).
function QPair(Lower, Upper: Cardinal): Boolean;
begin
  Result := ((Upper and $80000000) = 0) and ((Lower and $8000003C) = $8000003C) and
    ((((Lower shr 4) and $7C) or (Lower and 3)) in [$38..$3A]) and FastPair(0, Upper) and
    ((Upper and $40000000) = 0);
end;

// A pair a known spin loop may hold (TPS2VU0.SpinKnown): none touching
// memory or the VIF, ending the program or breaking. VFFree goes False for
// one that may read or write a VF register but VF00 (anything but an upper
// NOP and a lower integer, branch or flag op or an empty MOVE/MR32).
function SpinPair(Lower, Upper: Cardinal; var VFFree: Boolean): Boolean;
begin
  if (Upper and $78000000) <> 0 then
    Exit(False);
  if (Upper and $7FFFFFF) <> $2FF then
    VFFree := False;
  if (Upper and $80000000) <> 0 then
    Exit(True);
  if (Lower and $80000000) = 0 then
    Exit((Lower shr 25) in [$08, $09, $10..$18, $1A..$1C, $20, $21, $24, $25, $28, $29, $2C..$2F]);
  if (Lower and $3F) < $3C then
    Exit((Lower and $3F) in [$30, $31, $32, $34, $35]);
  case ((Lower shr 4) and $7C) or (Lower and 3) of
    $30, $31:
      if ((Lower shr 21) and $F) <> 0 then
        VFFree := False;
    $38..$3D, $40..$43, $64, $70..$7E:
      VFFree := False;
  else
    Exit(False);
  end;
  Result := True;
end;

function VectorLowerNoCall(Lower, Upper: Cardinal): Boolean;
begin
  if Upper and $80000000 <> 0 then
    Exit(True);
  if Lower and $80000000 = 0 then
    Exit((Lower shr 25) in [$00, $01, $04, $05, $08, $09, $10..$13, $1C,
        $20, $21, $24, $25, $28, $29, $2C..$2F]);
  if Lower and $3F < $3C then
    Exit((Lower and $3F) in [$30, $31, $32, $34, $35]);
  Result := (((Lower shr 4) and $7C) or (Lower and 3)) in
    [$30, $31, $34..$37, $3C..$43, $64, $68, $69];
end;

function SignExt11(V: Cardinal): Integer; inline;
begin
  Result := Integer(V and $7FF);
  if (Result and $400) <> 0 then
    Result := Result - $800;
end;

function IsBranch(Lo, Hi: Cardinal): Boolean; inline;
begin
  Result := ((Hi and $80000000) = 0) and ((Lo shr 25) in [$20, $21, $24, $25, $28, $29, $2C..$2F]);
end;

function StoresVUData(Lower, Upper: Cardinal): Boolean; inline;
begin
  Result := ((Upper and $80000000) = 0)
    and (((Lower shr 25) in [$01, $05])
    or (((Lower and $8000003C) = $8000003C)
    and ((((Lower shr 4) and $7C) or (Lower and 3)) in [$35, $37, $3F])));
end;

function SeparateBuffers(A: Pointer; ASize: NativeUInt; B: Pointer; BSize: NativeUInt): Boolean;
begin
  Result := (NativeUInt(A) + ASize <= NativeUInt(B)) or (NativeUInt(B) + BSize <= NativeUInt(A));
end;

type
  TPS2VUIntALU = record
    Dest, SourceA, SourceB, Imm: Integer;
    Alu: TJitAlu;
    Immediate, Truncate16: Boolean;
  end;

function DecodeIntegerLower(Op: Cardinal): TPS2VUIntALU;
begin
  Result.Dest := -1;
  Result.SourceA := Integer((Op shr 11) and 15);
  Result.SourceB := Integer((Op shr 16) and 15);
  Result.Alu := jaAdd;
  Result.Imm := 0;
  Result.Immediate := False;
  Result.Truncate16 := True;
  var Id := Integer((Op shr 6) and 15);
  if (Op and $80000000) <> 0 then
    case Op and $3F of
      $30:
        Result.Dest := Id;
      $31:
        begin
          Result.Dest := Id;
          Result.Alu := jaSub;
        end;
      $32:
        begin
          Result.Dest := Result.SourceB;
          Result.Immediate := True;
          Result.Imm := Integer((Op shr 6) and 31);
          if Result.Imm >= 16 then
            Dec(Result.Imm, 32);
        end;
      $34:
        begin
          Result.Dest := Id;
          Result.Alu := jaAnd;
          Result.Truncate16 := False;
        end;
      $35:
        begin
          Result.Dest := Id;
          Result.Alu := jaOr;
          Result.Truncate16 := False;
        end;
    end
  else if (Op shr 25) in [$08, $09] then
  begin
    Result.Dest := Result.SourceB;
    Result.Immediate := True;
    Result.Imm := Integer((Op and $7FF) or ((Op shr 10) and $7800));
    if (Op shr 25) = $09 then
      Result.Alu := jaSub;
  end;
end;

const
  IncomingVIHistory = -2;

function VIWritten(Lower, Upper: Cardinal): Integer;
begin
  Result := -1;
  if (Upper and $80000000) <> 0 then
    Exit;
  if (Lower and $80000000) = 0 then
  begin
    if (Lower shr 25) in [$04, $08, $09] then
      Result := Integer((Lower shr 16) and 15);
  end
  else
    case Lower and $3F of
      $30, $31, $34, $35:
        Result := Integer((Lower shr 6) and 15);
      $32:
        Result := Integer((Lower shr 16) and 15);
      $3C..$3F:
        case ((Lower shr 4) and $7C) or (Lower and 3) of
          $3C, $3E, $35, $37:
            Result := Integer((Lower shr 16) and 15);
          $34, $36:
            Result := Integer((Lower shr 11) and 15);
        end;
    end;
  if Result = 0 then
    Result := -1;
end;

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
type
  TVUImage = array[0..$3FFF] of Byte;

  TVUInput = record
    VF: TPS2VFArray;
    VI: TPS2VIArray;
    // TPS2VUState through BranchTarget. Start resets scoreboards and queues,
    // deriving their bases from this prefix. Absolute cycles are rebased on replay.
    Head: array[0..71] of Byte;
    Flags: Cardinal;
    LoadOld, BranchOld, JitClip, JitClipSet, JitLazyMAC: Cardinal;
  end;

  PVUDataSpan = ^TVUDataSpan;
  TVUDataSpan = packed record
    Offset, Size: Word;
  end;

  PVURecord = ^TVURecord;

  TVURecord = record
    Input: TVUInput;
    OutputVF: TPS2VFArray;
    OutputVI: TPS2VIArray;
    State: TPS2VUState;
    Key, CodeId: UInt64;
    Cycles: Int64;
    Pairs, Size, Kicks: Integer;
    JitPairs: Int64;
    ExitControl: Cardinal;
    LoadReg, BranchReg: Integer;
    LoadOld, BranchOld, ClipVisible, JitClip, JitClipSet, JitLazyMAC: Cardinal;
    KickStart: Int64;
    KickAddress: Cardinal;
    KickCount, KickNextTag, KickEnd: Integer;
    Ready: array[0..31, 0..3] of Int64;
    ReadyAny: array[0..31] of Int64;
    Inputs, Writes, InputStart, WriteStart: Integer;
    Recent: Boolean;
    SpanMiss: Byte;
    Spans: array[0..255] of TVUDataSpan;
    // Room for the kick stream as well as both images of touched spans.
    Bytes: array[0..27 * 1024 - 1] of Byte;
  end;

  PVUChunk = ^TVUChunk;

  TVUChunk = array[0..63] of TVURecord;
  // Only for uninterrupted VIF1 launches. Record complete programs, including
  // ordered PATH1 packets and changes to local RAM. Both reads and stores
  // participate in validation so partial vector writes retain untouched lanes.
  // Clock replacement limits storage to 4096 entries allocated in chunks.

  TVUReuse = class
  private
    const
      MinPairs = 256;
      MissWindow = 256;
      MinHits = 16;
      SpanRetry = 8;
    var
      FChunks: array[0..63] of PVUChunk;
      FSlots: array[0..4095] of PVURecord;
      FIndex: array[0..131071, 0..1] of PVURecord;
      FSeen: array[0..65535] of UInt64;
      FShort: array[0..2047] of Boolean;
      FNext, FCold, FMisses, FHits: Integer;
      FStreaming: Boolean;
      FCode: array[0..15] of TVUImage;
      FVersion: array[0..15] of UInt64;
      FId, FCounter: UInt64;
      FGen: Cardinal;
      FData: TVUImage;
      FRecording: PVURecord;
    function CodeId(V: TPS2VUCore): UInt64;
    procedure Replay(V: TPS2VUCore; R: PVURecord);
    procedure Finish(V: TPS2VUCore; R: PVURecord; N: Int64);
  public
    destructor Destroy; override;
    procedure Packet(Address: Cardinal; Data: PByte; Count: Integer);
    procedure Execute(V: TPS2VUCore; MaxPairs: Integer);
  end;

// Hash selects a candidate only. All bytes including both local memories
// must match before a program result can be used. Size is a multiple of 128.
function VUHash(P: Pointer; Size: NativeInt): UInt64;
asm
        .       NOFRAME
        vpxor   ymm0, ymm0, ymm0
        vpxor   ymm1, ymm1, ymm1
        vpxor   ymm2, ymm2, ymm2
        vpxor   ymm3, ymm3, ymm3

@@Loop:
        vpaddd  ymm0, ymm0, [rcx]
        vpaddd  ymm1, ymm1, [rcx + 32]
        vpaddd  ymm2, ymm2, [rcx + 64]
        vpaddd  ymm3, ymm3, [rcx + 96]
        vpshufd ymm0, ymm0, $39
        vpshufd ymm1, ymm1, $93
        vpxor   ymm2, ymm2, ymm0
        vpxor   ymm3, ymm3, ymm1
        add     rcx, 128
        sub     rdx, 128
        jnz     @@Loop
        vpxor   ymm2, ymm2, ymm1
        vpxor   ymm3, ymm3, ymm0
        vpaddd  ymm0, ymm2, ymm3
        vextracti128 xmm1, ymm0, 1
        vpxor   xmm0, xmm0, xmm1
        vpshufd xmm1, xmm0, $4E
        vpaddd  xmm0, xmm0, xmm1
        vmovq   rax, xmm0
        vzeroupper
end;

// Compare the packed input to its original RAM locations. Each span
// contains a positive multiple of 16 bytes, with no readable padding.
function VUEqualSpans(Input, Data: PByte; Spans: PVUDataSpan; Count: Integer): Boolean;
asm
        .       NOFRAME
        test    r9d, r9d
        jz      @@Equal
@@Span:
        movzx   eax, word ptr[r8]
        movzx   r10d, word ptr[r8 + 2]
        add     rax, rdx
        cmp     r10d, 64
        jb      @@Tail
@@Chunk:
        vmovdqu ymm0, [rcx]
        vmovdqu ymm1, [rcx + 32]
        vpxor   ymm0, ymm0, [rax]
        vpxor   ymm1, ymm1, [rax + 32]
        vpor    ymm0, ymm0, ymm1
        vptest  ymm0, ymm0
        jnz     @@Different
        add     rcx, 64
        add     rax, 64
        sub     r10d, 64
        cmp     r10d, 64
        jae     @@Chunk
@@Tail:
        test    r10d, 32
        jz      @@Last
        vmovdqu ymm0, [rcx]
        vpxor   ymm0, ymm0, [rax]
        vptest  ymm0, ymm0
        jnz     @@Different
        add     rcx, 32
        add     rax, 32
@@Last:
        test    r10d, 16
        jz      @@Next
        vmovdqu xmm0, [rcx]
        vpxor   xmm0, xmm0, [rax]
        vptest  xmm0, xmm0
        jnz     @@Different
        add     rcx, 16
@@Next:
        add     r8, 4
        dec     r9d
        jnz     @@Span
@@Equal:
        mov     eax, 1
        vzeroupper
        ret
@@Different:
        xor     eax, eax
        vzeroupper
end;

destructor TVUReuse.Destroy;
begin
  for var P in FChunks do
    if P <> nil then
      FreeMem(P);
  inherited;
end;

function TVUReuse.CodeId(V: TPS2VUCore): UInt64;
begin
  // An upload increments the generation even if it restores identical
  // microcode. Retain the identity only after comparing the full image.
  if (FId = 0) or (FGen <> V.FCodeGen) then
  begin
    FGen := V.FCodeGen;
    var I := Integer(VUHash(V.FCode, $4000) and High(FCode));
    if (FVersion[I] = 0) or not SameBlocksAVX2(V.FCode, @FCode[I], $4000) then
    begin
      Inc(FCounter);
      FVersion[I] := FCounter;
      Move(V.FCode^, FCode[I], $4000);
    end;
    FId := FVersion[I];
  end;
  Result := FId;
end;

procedure TVUReuse.Packet(Address: Cardinal; Data: PByte; Count: Integer);
begin
  var R := FRecording;
  if R = nil then
    Exit;
  var N := Count * 16;
  var Control := ReadHostMXCSR;
  if (N + 12 > SizeOf(R.Bytes) - R.Size) or ((Control and $FFDF) <> (R.Input.Flags and $FFDF)) then
  begin
    FRecording := nil;
    Exit;
  end;
  var P: PByte := @R.Bytes[R.Size];
  PCardinal(P)^ := Address;
  PInteger(P + 4)^ := N;
  PCardinal(P + 8)^ := Control;
  CopyQuadsAVX2(Data, P + 12, N);
  Inc(R.Size, N + 12);
  Inc(R.Kicks);
end;

// Rebase four registers per turn. Leave VF00, empty registers and
// individual unwritten lanes unchanged, including their zero deadlines.
procedure ReplayReady(Source, Dest, SourceAny, DestAny: PInt64; Delta: Int64);
asm
        .       NOFRAME
        vpbroadcastq ymm0, [rsp + 40]
        vpxor   ymm1, ymm1, ymm1
        xor     eax, eax
@@Next:
        vmovdqu ymm2, [r8 + rax]
        vpcmpeqq ymm3, ymm2, ymm1
        vpandn  ymm3, ymm3, ymm0
        vpaddq  ymm2, ymm2, ymm3
        vmovdqu [r9 + rax], ymm2
        vmovdqu ymm4, [rcx + rax * 4]
        vpermq  ymm2, ymm3, $00
        vpcmpeqq ymm5, ymm4, ymm1
        vpandn  ymm5, ymm5, ymm2
        vpaddq  ymm4, ymm4, ymm5
        vmovdqu [rdx + rax * 4], ymm4
        vmovdqu ymm4, [rcx + rax * 4 + 32]
        vpermq  ymm2, ymm3, $55
        vpcmpeqq ymm5, ymm4, ymm1
        vpandn  ymm5, ymm5, ymm2
        vpaddq  ymm4, ymm4, ymm5
        vmovdqu [rdx + rax * 4 + 32], ymm4
        vmovdqu ymm4, [rcx + rax * 4 + 64]
        vpermq  ymm2, ymm3, $AA
        vpcmpeqq ymm5, ymm4, ymm1
        vpandn  ymm5, ymm5, ymm2
        vpaddq  ymm4, ymm4, ymm5
        vmovdqu [rdx + rax * 4 + 64], ymm4
        vmovdqu ymm4, [rcx + rax * 4 + 96]
        vpermq  ymm2, ymm3, $FF
        vpcmpeqq ymm5, ymm4, ymm1
        vpandn  ymm5, ymm5, ymm2
        vpaddq  ymm4, ymm4, ymm5
        vmovdqu [rdx + rax * 4 + 96], ymm4
        add     eax, 32
        cmp     eax, 256
        jb      @@Next
        mov     rax, [r8]
        vmovdqu ymm4, [rcx]
        mov     [r9], rax
        vmovdqu [rdx], ymm4
        vzeroupper
end;

procedure TVUReuse.Replay(V: TPS2VUCore; R: PVURecord);
begin
  // Only the prefix copied by each kick changes. Preserve the tail of the
  // previous packet: a PATH1 transfer can continue an earlier partial tag.
  var P: PByte := @R.Bytes[0];
  if (R.Kicks > 0) and (V.FKickBuf = nil) then
    SetLength(V.FKickBuf, 1024);
  for var I := 1 to R.Kicks do
  begin
    var N := PInteger(P + 4)^;
    CopyQuadsAVX2(P + 12, @V.FKickBuf[0], N);
    // A masked inexact conversion may have set the precision flag before
    // this packet. Preserve the actual word observed at each publication.
    var Control := PCardinal(P + 8)^;
    if ReadHostMXCSR <> Control then
      WriteHostMXCSR(Control);
    V.FOnKick(PCardinal(P)^, @V.FKickBuf[0]);
    Inc(P, N + 12);
  end;
  P := PByte(@R.Bytes[0]) + R.WriteStart;
  var Base := 0;
  if R.Kicks > 0 then
    Base := Integer(PCardinal(@R.Bytes[0])^ and $3FFF);
  for var I := R.Inputs to R.Inputs + R.Writes - 1 do
  begin
    var Size := Integer(R.Spans[I].Size);
    var Address := Integer(R.Spans[I].Offset);
    if Size and $8000 <> 0 then
      CopyQuadsAVX2(@R.Bytes[12 + ((Address - Base) and $3FFF)], V.FData + Address, Size and $7FFF)
    else
    begin
      CopyQuadsAVX2(P, V.FData + Address, Size);
      Inc(P, Size);
    end;
  end;
  V.FVF^ := R.OutputVF;
  V.FVI^ := R.OutputVI;
  var Delta := V.S.Cycles - R.Cycles;
  var Previous := V.S;
  V.S := R.State;
  Inc(V.S.Cycles, Delta);
  // Start clears the counts, not the physical queue slots. SaveRun can
  // observe even retired entries; untouched slots retain the caller's data.
  for var I := 0 to 3 do
  begin
    if R.State.FlagQReady[I] > R.Cycles + 3 then
      Inc(V.S.FlagQReady[I], Delta)
    else
    begin
      V.S.FlagQReady[I] := Previous.FlagQReady[I];
      V.S.FlagQMAC[I] := Previous.FlagQMAC[I];
      V.S.FlagQStatus[I] := Previous.FlagQStatus[I];
    end;
    if R.State.ClipQReady[I] > R.Cycles + 3 then
      Inc(V.S.ClipQReady[I], Delta)
    else
    begin
      V.S.ClipQReady[I] := Previous.ClipQReady[I];
      V.S.ClipQValue[I] := Previous.ClipQValue[I];
    end;
  end;
  ReplayReady(@R.Ready, @V.FReady, @R.ReadyAny, @V.FReadyAny, Delta);
  V.FLoadReg := R.LoadReg;
  V.FBranchReg := R.BranchReg;
  V.FLoadOld := R.LoadOld;
  V.FBranchOld := R.BranchOld;
  V.FClipVisible := R.ClipVisible;
  V.FJitClip := R.JitClip;
  V.FJitClipSet := R.JitClipSet;
  V.FJitLazyMAC := R.JitLazyMAC;
  if R.Kicks > 0 then
  begin
    V.FKickStart := R.KickStart + Delta;
    V.FKickAddress := R.KickAddress;
    V.FKickCount := R.KickCount;
    V.FKickNextTag := R.KickNextTag;
    V.FKickEnd := R.KickEnd;
    V.FKickDue := V.FKickStart + Int64(2) * V.FKickCount;
  end;
  Inc(V.FJitRuns, R.JitPairs);
  Inc(V.Executed, R.Pairs);
  Inc(V.Touched);
  Inc(V.FReusedPairs, R.Pairs);
  if ReadHostMXCSR <> R.ExitControl then
    WriteHostMXCSR(R.ExitControl);
end;

// Find the next nonzero marker (Invert = -1) or gap (Invert = 0).
// Reuse is AVX2-only. Overlap the last vector to stay inside the map.
function NextMarker(Markers: PByte; At, Invert: Integer): Integer;
asm
        .       NOFRAME
        mov     edx, edx
        vpxor   ymm0, ymm0, ymm0
        cmp     edx, 992
        ja      @@Tail
@@Scan:
        vpcmpeqb ymm1, ymm0, [rcx + rdx]
        vpmovmskb eax, ymm1
        xor     eax, r8d
        jnz     @@Found
        add     edx, 32
        cmp     edx, 992
        jbe     @@Scan
@@Tail:
        cmp     edx, 1024
        jae     @@End
        vpcmpeqb ymm1, ymm0, [rcx + 992]
        vpmovmskb eax, ymm1
        xor     eax, r8d
        mov     ecx, edx                // low five bits: offset in the last vector
        shr     eax, cl
        test    eax, eax
        jz      @@End
@@Found:
        bsf     eax, eax
        add     eax, edx
        vzeroupper
        ret
@@End:
        mov     eax, 1024
        vzeroupper
end;

procedure TVUReuse.Finish(V: TPS2VUCore; R: PVURecord; N: Int64);

  function Capture(Source: PByte; First, Past, Index: Integer): Boolean;
  begin
    var Bytes := (Past - First) * 16;
    Result := (Index < Length(R.Spans)) and (R.Size + Bytes <= SizeOf(R.Bytes));
    if not Result then
      Exit;
    R.Spans[Index].Offset := Word(First * 16);
    R.Spans[Index].Size := Word(Bytes);
    CopyQuadsAVX2(Source + First * 16, @R.Bytes[R.Size], Bytes);
    Inc(R.Size, Bytes);
  end;

  var OriginalSize: Integer;

  function CaptureWrite(First, Past, Index: Integer): Boolean;
  begin
    if Index >= Length(R.Spans) then
      Exit(False);
    // Kicks precede the final RAM image. A store after the GIF sampled
    // a quadword can change it, so compare every byte before sharing it.
    var Address := First * 16;
    var Bytes := (Past - First) * 16;
    // Keep the original admission policy, including partially written RAM.
    Inc(OriginalSize, Bytes);
    if OriginalSize > SizeOf(R.Bytes) then
      Exit(False);
    if R.Kicks > 0 then
    begin
      var Base := Integer(PCardinal(@R.Bytes[0])^ and $3FFF);
      var Size := PInteger(@R.Bytes[4])^;
      var Offset := (Address - Base) and $3FFF;
      if (Offset + Bytes <= Size) and SameQuads(V.FData + Address, @R.Bytes[12 + Offset], Bytes) then
      begin
        R.Spans[Index].Offset := Word(Address);
        // The size is at most 16 KiB. Bit 15 in a write descriptor
        // selects the first packet, whose address recovers the offset.
        R.Spans[Index].Size := Word(Bytes or $8000);
        Exit(True);
      end;
    end;
    Result := Capture(V.FData, First, Past, Index);
  end;

begin
  if (V.Executed - N < MinPairs) or V.S.Running or V.FKickPending then
    Exit;
  R.Pairs := V.Executed - N;
  R.OutputVF := V.FVF^;
  R.OutputVI := V.FVI^;
  R.State := V.S;
  R.JitPairs := V.FJitRuns - R.JitPairs;
  R.LoadReg := V.FLoadReg;
  R.BranchReg := V.FBranchReg;
  R.LoadOld := V.FLoadOld;
  R.BranchOld := V.FBranchOld;
  R.ClipVisible := V.FClipVisible;
  R.JitClip := V.FJitClip;
  R.JitClipSet := V.FJitClipSet;
  R.JitLazyMAC := V.FJitLazyMAC;
  R.KickStart := V.FKickStart;
  R.KickAddress := V.FKickAddress;
  R.KickCount := V.FKickCount;
  R.KickNextTag := V.FKickNextTag;
  R.KickEnd := V.FKickEnd;
  Move(V.FReady, R.Ready, SizeOf(R.Ready));
  Move(V.FReadyAny, R.ReadyAny, SizeOf(R.ReadyAny));
  // Every read and store validates the entire quadword, even on a
  // partial write. Keep adjacent quadwords together, never bridge a gap.
  R.InputStart := R.Size;
  R.Inputs := 0;
  var At := 0;
  while At < Length(V.FTouched) do
  begin
    var First := NextMarker(@V.FTouched[0], At, -1);
    if First = Length(V.FTouched) then
      Break;
    At := NextMarker(@V.FTouched[0], First + 1, 0);
    if not Capture(@FData[0], First, At, R.Inputs) then
      Exit;
    Inc(R.Inputs);
  end;
  R.WriteStart := R.Size;
  OriginalSize := R.Size;
  R.Writes := 0;
  for var I := 0 to R.Inputs - 1 do
  begin
    At := R.Spans[I].Offset div 16;
    var Past := At + R.Spans[I].Size div 16;
    while At < Past do
    begin
      var First := At;
      while At < Past do
      begin
        var Before := PPS2Reg128(@FData[At * 16]);
        var After := PPS2Reg128(V.FData + At * 16);
        if (Before.Lo = After.Lo) and (Before.Hi = After.Hi) then
          Break;
        Inc(At);
      end;
      if At > First then
      begin
        if not CaptureWrite(First, At, R.Inputs + R.Writes) then
          Exit;
        Inc(R.Writes);
      end;
      Inc(At);
    end;
  end;
  var B := R.Key and High(FIndex);
  FIndex[B, 1] := FIndex[B, 0];
  FIndex[B, 0] := R;
end;

{$IFDEF PS2_CHECKED}{$Q-}{$ENDIF} // hash multiplication wraps modulo 2^64
procedure TVUReuse.Execute(V: TPS2VUCore; MaxPairs: Integer);
begin
  var N := V.Executed;
  // Short programs cannot populate the cache. Avoid hashing and copying
  // their inputs until a longer run at the same entry reopens admission.
  var Entry := (V.S.TPC and V.FCodeMask) shr 3;
  if FShort[Entry] then
  begin
    V.Run(MaxPairs);
    FShort[Entry] := V.Executed - N < MinPairs;
    Exit;
  end;
  // Admission filter: avoid copying local RAM for constantly changing inputs.
  var H := VUHash(V.FVF, 512) xor (UInt64(V.S.TPC) shl 24) xor V.FVI[26];
  H := (H xor (H shr 32)) * UInt64($9E3779B97F4A7C15);
  var Bucket := Word(H shr 48);
  if FSeen[Bucket] <> H then
  begin
    FSeen[Bucket] := H;
    V.Run(MaxPairs);
    FShort[Entry] := V.Executed - N < MinPairs;
    Exit;
  end;
  H := H xor VUHash(V.FVI, 128);
  H := (H xor (H shr 32)) * UInt64($9E3779B97F4A7C15);
  H := H xor (H shr 48);
  var Id := CodeId(V);
  var R: PVURecord;
  var B := H and High(FIndex);
  var Previous: PVURecord := nil;
  var RepeatMiss := False;
  // The wide graph may depend on the incoming sticky precision bit.
  var Flags := ReadHostMXCSR or (Cardinal(Ord(PS2MulLostBit)) shl 16);
  for var Way := 0 to 1 do
  begin
    R := FIndex[B, Way];
    if (R <> nil) and (R.Key = H) and (R.CodeId = Id)
      and (R.Input.Flags = Flags) and CompareMem(@R.Input.Head, @V.S, SizeOf(R.Input.Head))
      and (R.Input.LoadOld = V.FLoadOld) and (R.Input.BranchOld = V.FBranchOld)
      and (R.Input.JitClip = V.FJitClip) and (R.Input.JitClipSet = V.FJitClipSet) and (R.Input.JitLazyMAC = V.FJitLazyMAC)
      and SameBlocksAVX2(@R.Input.VF, V.FVF, 512) and SameBlocksAVX2(@R.Input.VI, V.FVI, 128) then
    begin
      if VUEqualSpans(PByte(@R.Bytes[0]) + R.InputStart, V.FData, @R.Spans[0], R.Inputs) then
      begin
        FCold := 0;
        if FHits < MinHits then
          Inc(FHits);
        if FHits >= MinHits then
          FStreaming := False;
        R.Recent := True;
        R.SpanMiss := 0;
        Replay(V, R);
        Exit;
      end;
      if Previous = nil then
        Previous := R
      else
        RepeatMiss := True;
    end;
  end;
  // Both ways match the live registers but not the local RAM. Probe
  // them as usual, recording a replacement only periodically while
  // the input stream keeps changing.
  if RepeatMiss then
  begin
    Previous.SpanMiss := (Previous.SpanMiss + 1) mod SpanRetry;
    if Previous.SpanMiss <> 0 then
    begin
      V.Run(MaxPairs);
      Exit;
    end;
  end;
  // Measure actual reuse among repeated inputs. A streaming workload
  // still probes existing entries and periodically records a new one.
  if FMisses >= MissWindow then
  begin
    FStreaming := FHits < MinHits;
    FMisses := 0;
    FHits := 0;
  end;
  Inc(FMisses);
  if FStreaming and ((FMisses and 7) <> 0) then
  begin
    V.Run(MaxPairs);
    Exit;
  end;
  // Repeated register inputs can still miss on VU memory. Back off
  // after a full cache of misses, then periodically retry.
  if FCold >= Length(FSlots) then
  begin
    Inc(FCold);
    if FCold >= 4 * Length(FSlots) then
      FCold := 0;
    V.Run(MaxPairs);
    Exit;
  end;
  // A new event lands at least four cycles after Start. Older saved
  // deadlines beyond this horizon cannot be distinguished on replay.
  for var I := 0 to 3 do
    if (V.S.FlagQReady[I] > V.S.Cycles + 3) or (V.S.ClipQReady[I] > V.S.Cycles + 3) then
    begin
      V.Run(MaxPairs);
      Exit;
    end;
  while (FSlots[FNext] <> nil) and FSlots[FNext].Recent do
  begin
    FSlots[FNext].Recent := False;
    FNext := (FNext + 1) and High(FSlots);
  end;
  R := FSlots[FNext];
  if R = nil then
  begin
    var Page := FNext div (High(TVUChunk) + 1);
    var Chunk: PVUChunk;
    GetMem(Chunk, SizeOf(TVUChunk));
    FChunks[Page] := Chunk;
    for var I := 0 to High(TVUChunk) do
    begin
      Chunk[I].Key := 0;
      Chunk[I].Recent := False;
      FSlots[Page * (High(TVUChunk) + 1) + I] := @Chunk[I];
    end;
    R := FSlots[FNext];
  end;
  for var Way := 0 to 1 do
    if FIndex[R.Key and High(FIndex), Way] = R then
      FIndex[R.Key and High(FIndex), Way] := nil;
  R.Recent := False;
  R.SpanMiss := 0;
  R.Input.VF := V.FVF^;
  R.Input.VI := V.FVI^;
  Move(V.S, R.Input.Head, SizeOf(R.Input.Head));
  R.Input.Flags := Flags;
  R.Input.LoadOld := V.FLoadOld;
  R.Input.BranchOld := V.FBranchOld;
  R.Input.JitClip := V.FJitClip;
  R.Input.JitClipSet := V.FJitClipSet;
  R.Input.JitLazyMAC := V.FJitLazyMAC;
  R.JitPairs := V.FJitRuns;
  Move(V.FData^, FData, $4000);
  FillChar(V.FTouched, SizeOf(V.FTouched), 0);
  R.Size := 0;
  R.Kicks := 0;
  R.Cycles := V.S.Cycles;
  R.CodeId := Id;
  R.Key := H;
  FRecording := R;
  try
    V.Run(MaxPairs);
    FShort[Entry] := V.Executed - N < MinPairs;
    // Only the sticky precision bit may have changed. The input key still
    // includes all incoming status bits as well as the rounding controls.
    var Control := ReadHostMXCSR;
    if (FRecording <> nil) and not FShort[Entry] and ((Control and $FFDF) = (Flags and $FFDF)) then
    begin
      R.ExitControl := Control;
      Inc(FCold);
      Finish(V, R, N);
      FNext := (FNext + 1) and High(FSlots);
    end;
  finally
    FRecording := nil;
  end;
end;
{$IFDEF PS2_CHECKED}{$Q+}{$ENDIF}
{$ENDIF}

{ TPS2VUCore }

constructor TPS2VUCore.Create(Index: Integer; VF: PPS2VFArray; VI: PPS2VIArray; Code, Data: PByte; CodeSize, DataSize: Cardinal);
begin
  inherited Create;
  FIndex := Index;
  FLanesXYZ.UW[0] := $FFFFFFFF;
  FLanesXYZ.UW[1] := $FFFFFFFF;
  FLanesXYZ.UW[2] := $FFFFFFFF;
  FLanesXYZ.UW[3] := 0;
  FVF := VF;
  FVI := VI;
  FCode := Code;
  FData := Data;
  FCodeMask := CodeSize - 1;
  FDataMask := DataSize - 1;
  FEmitClipSlot := -1;
  FEmitPC := -1;
  FEmitMACSrc := -1;
  FEmitStatusSrc := -1;
  FEmitClipSrc := -1;
  KeepStart(0);
  FVectorMemorySafe :=
    SeparateBuffers(Data, DataSize, Code, CodeSize)
    and SeparateBuffers(Data, DataSize, VF, SizeOf(TPS2VFArray))
    and SeparateBuffers(Data, DataSize, VI, SizeOf(TPS2VIArray))
    and SeparateBuffers(Data, DataSize, Self, NativeUInt(InstanceSize))
    and SeparateBuffers(VF, SizeOf(TPS2VFArray), VI, SizeOf(TPS2VIArray))
    and SeparateBuffers(VF, SizeOf(TPS2VFArray), Code, CodeSize)
    and SeparateBuffers(VI, SizeOf(TPS2VIArray), Code, CodeSize)
    and SeparateBuffers(VF, SizeOf(TPS2VFArray), Self, NativeUInt(InstanceSize))
    and SeparateBuffers(VI, SizeOf(TPS2VIArray), Self, NativeUInt(InstanceSize))
    and SeparateBuffers(Code, CodeSize, Self, NativeUInt(InstanceSize));
  SetLength(FPairs, CodeSize div 8);
  SetLength(FBodies, CodeSize div 8);
{$IFDEF PS2_CHECKED}
  if ((NativeUInt(@S.ACC) - NativeUInt(Self)) and 15) <> 0 then
    raise Exception.Create('VU core: S.ACC is not on a 16-byte boundary of the instance (' + VectorOffsets + ')');
{$ENDIF}
  FBlockMap := TPS2VUBlockCache.Create;
  SetLength(FBlockMap.FastEntries, CodeSize div 8);
  FBlockMap.Hints := TDictionary<UInt64, Integer>.Create;
  Reset;
end;

function TPS2VUBlockCache.KeepMaddRegion(const Plan: TPS2VUMaddRegion): PPS2VUMaddRegion;
begin
  for var Region in MaddRegions do
    if (Region <> nil) and CompareMem(Region, @Plan, SizeOf(Plan)) then
      Exit(Region);
  var Index := Length(MaddRegions);
  SetLength(MaddRegions, Index + 1);
  New(Result);
  Result^ := Plan;
  MaddRegions[Index] := Result;
end;

function TPS2VUBlockCache.KeepParallelMaddRegion(const Plan: TPS2VUParallelMaddRegion): PPS2VUParallelMaddRegion;
begin
  for var Region in ParallelMaddRegions do
    if (Region <> nil) and CompareMem(Region, @Plan, SizeOf(Plan)) then
      Exit(Region);
  var Index := Length(ParallelMaddRegions);
  SetLength(ParallelMaddRegions, Index + 1);
  New(Result);
  Result^ := Plan;
  ParallelMaddRegions[Index] := Result;
end;

function TPS2VUBlockCache.KeepLoadedMaddRegion(const Plan: TPS2VULoadedMaddRegion): PPS2VULoadedMaddRegion;
begin
  for var Region in LoadedMaddRegions do
    if (Region <> nil) and CompareMem(Region, @Plan, SizeOf(Plan)) then
      Exit(Region);
  var Index := Length(LoadedMaddRegions);
  SetLength(LoadedMaddRegions, Index + 1);
  New(Result);
  Result^ := Plan;
  LoadedMaddRegions[Index] := Result;
end;

function TPS2VUBlockCache.KeepParallelMulRegion(const Plan: TPS2VUParallelMulRegion): PPS2VUParallelMulRegion;
begin
  for var Region in ParallelMulRegions do
    if (Region <> nil) and CompareMem(Region, @Plan, SizeOf(Plan)) then
      Exit(Region);
  var Index := Length(ParallelMulRegions);
  SetLength(ParallelMulRegions, Index + 1);
  New(Result);
  Result^ := Plan;
  ParallelMulRegions[Index] := Result;
end;

function TPS2VUBlockCache.KeepNumericalRegion(const Plan: TPS2VUMixedNumericalRegion): PPS2VUMixedNumericalRegion;
begin
  for var Region in NumericalRegions do
    if (Region <> nil) and CompareMem(Region, @Plan, NativeUInt(@Plan.WavePlan) - NativeUInt(@Plan)) then
      Exit(Region);
  var Index := Length(NumericalRegions);
  SetLength(NumericalRegions, Index + 1);
  New(Result);
  Result^ := Plan;
  PS2PlanMixedWaves(Slice(Result.Terms, Result.Count), Result.WavePlan);
  NumericalRegions[Index] := Result;
end;

function TPS2VUBlockCache.KeepVertexStage(const Plan: TPS2VUVertexStage): PPS2VUVertexStage;
begin
  for var Stage in VertexStages do
    if (Stage <> nil) and CompareMem(Stage, @Plan, NativeUInt(@Plan.WavePlan) - NativeUInt(@Plan)) then
      Exit(Stage);
  var Index := Length(VertexStages);
  SetLength(VertexStages, Index + 1);
  New(Result);
  Result^ := Plan;
  VertexStages[Index] := Result;
end;

function TPS2VUBlockCache.KeepMatrixStage(const Plan: TPS2VUMatrixStage): PPS2VUMatrixStage;
begin
  for var Stage in MatrixStages do
    if CompareMem(Stage, @Plan, SizeOf(Plan)) then
      Exit(Stage);
  var Index := Length(MatrixStages);
  SetLength(MatrixStages, Index + 1);
  New(Result);
  Result^ := Plan;
  MatrixStages[Index] := Result;
end;

procedure TPS2VUBlockCache.ClearMaddRegions;
begin
  for var Stage in MatrixStages do
    Dispose(Stage);
  SetLength(MatrixStages, 0);
  for var Region in MaddRegions do
    if Region <> nil then
      Dispose(Region);
  SetLength(MaddRegions, 0);
  for var Region in ParallelMaddRegions do
    if Region <> nil then
      Dispose(Region);
  SetLength(ParallelMaddRegions, 0);
  for var Region in LoadedMaddRegions do
    if Region <> nil then
      Dispose(Region);
  SetLength(LoadedMaddRegions, 0);
  for var Region in ParallelMulRegions do
    if Region <> nil then
      Dispose(Region);
  SetLength(ParallelMulRegions, 0);
  for var Region in NumericalRegions do
    if Region <> nil then
      Dispose(Region);
  SetLength(NumericalRegions, 0);
  for var Stage in VertexStages do
    if Stage <> nil then
      Dispose(Stage);
  SetLength(VertexStages, 0);
  for var Loop in LoopPlans do
    Loop.Free;
  SetLength(LoopPlans, 0);
end;

destructor TPS2VUCore.Destroy;
begin
  FReuse.Free;
  FJit.Free;
  if FBlockMap <> nil then
  begin
    FillChar(FLoopMemoPlans, SizeOf(FLoopMemoPlans), 0);
    FBlockMap.ClearMaddRegions;
    FBlockMap.Hints.Free;
  end;
  FBlockMap.Free;
  FMacroMap.Free;
  FMacroJit.Free;
  if FMacroBatches <> nil then
    for var Batch in FMacroBatches.Values do
      Dispose(Batch);
  FMacroBatches.Free;
  FMacroBatchJit.Free;
  inherited;
end;

procedure TPS2VUCore.SetOnKick(Handler: TPS2VUKick);
begin
  FPacketSink := False;
  FOnKick := Handler;
end;

procedure TPS2VUCore.SetPacketSink(Handler: TPS2VUKick);
begin
  FPacketSink := True;
  FOnKick := Handler;
end;

procedure TPS2VUCore.UseJitModel;
begin
  FLoopMemoModel := True;
  FreeAndNil(FJit);
  FBlockMap.Clear;
  FBlockMap.Hints.Clear;
  FillChar(FLoopMemoPlans, SizeOf(FLoopMemoPlans), 0);
  FBlockMap.ClearMaddRegions;
  if Length(FBlockMap.FastEntries) <> 0 then
    FillChar(FBlockMap.FastEntries[0], Length(FBlockMap.FastEntries) * SizeOf(TPS2VUFastEntry), 0);
  FBlockCount := 0;
  for var K := 0 to High(FPairs) do
  begin
    FPairs[K].Native := nil;
    FPairs[K].Heat := 0;
    FPairs[K].Entry := False;
    FBodies[K] := nil;
  end;
  if VURegionEnabled and (FIndex = 1) and FVectorMemorySafe then
  begin
    FJit := CreateJitModel(64 * 1024 * 1024);
    FJit.ReserveAuxiliary(32 * 1024 * 1024);
  end
  else
    FJit := CreateJitModel(32 * 1024 * 1024);
  FUseJit := True;
end;

// All generated code dropped (none is running here). Re-uploaded
// microprograms may replace every pair, so the cache is bounded rather than
// retaining old code.
procedure TPS2VUCore.NoteCodeWritten;
begin
  if FCodeGen = High(Cardinal) then
  begin
    FCodeGen := 0;
    FreeAndNil(FReuse);
  end
  else
    Inc(FCodeGen);
end;

function TPS2VUCore.TryUploadMicroWords(Offset: Cardinal; Source: PCardinal; Count: Integer): Boolean;
begin
  Result := False;
  if (FIndex <> 1)
    or (FCodeMask <> $3FFF)
    or (FCode = nil)
    or (Source = nil)
    or ((Offset and 3) <> 0)
    or (Offset > FCodeMask)
    or (Count <= 0) then
    Exit;
  if (Cardinal(Count) > (FCodeMask + 1 - Offset) div 4) or (FCodeGen > High(Cardinal) - Cardinal(Count)) then
    Exit;
  var Bytes := NativeUInt(Count) * SizeOf(Cardinal);
  if (NativeUInt(Source) > High(NativeUInt) - Bytes) or (NativeUInt(FCode) > High(NativeUInt) - FCodeMask - 1) then
    Exit;
  // A synthetic input can read earlier code writes or the changing code
  // generation. Keep word-by-word order for all such sources/destinations.
  if not SeparateBuffers(Source, Bytes, FCode, FCodeMask + 1)
    or not SeparateBuffers(Source, Bytes, Self, NativeUInt(InstanceSize))
    or not SeparateBuffers(FCode, FCodeMask + 1, Self, NativeUInt(InstanceSize)) then
    Exit;
  Move(Source^, (FCode + Offset)^, Bytes);
  Inc(FCodeGen, Cardinal(Count));
  Result := True;
end;

procedure TPS2VUCore.ResetJit;
begin
  Inc(FJitResets);
  FJit.Reset;
  FBlockMap.Clear;
  FBlockMap.Hints.Clear;
  FillChar(FLoopMemoPlans, SizeOf(FLoopMemoPlans), 0);
  FBlockMap.ClearMaddRegions;
  if Length(FBlockMap.FastEntries) <> 0 then
    FillChar(FBlockMap.FastEntries[0], Length(FBlockMap.FastEntries) * SizeOf(TPS2VUFastEntry), 0);
  FBlockCount := 0;
  for var K := 0 to High(FPairs) do
  begin
    FPairs[K].Native := nil;
    FPairs[K].Entry := False;
    FBodies[K] := nil;
  end;
end;

// A COP2 macro arithmetic operation (Upper's register arithmetic: ADD,
// SUB, MUL, MADD, MSUB and their broadcast, Q, I and ACC forms) as generated
// code of its own (FMacroJit, never dropped: the EE's code calls it too),
// made once per opcode: the operands, the routines for the host rounding
// (FMath, which must be for it), the MAC/status flags and the masked write,
// as Macro does them. The code takes the core as its first argument. nil:
// not such an operation, or no room or generated code here.
function TPS2VUCore.MacroCode(Op: Cardinal): Pointer;
const
  // A slot's code for an opcode left to Macro's own path.
  Interpreted = Pointer(1);
begin
  var Slot: PPS2VUMacroCode := @FMacroCode[Cardinal(UInt64(Op) * $9E3779B1) shr 22];
  if (Slot.Op <> Op) or (Slot.Code = nil) then
  begin
    // (The table caches the dictionary: each opcode is compiled once.)
    if FMacroMap = nil then
      FMacroMap := TDictionary<Cardinal, Pointer>.Create;
    var Code: Pointer;
    if not FMacroMap.TryGetValue(Op, Code) then
    begin
      Code := Interpreted;
      var F := Op and $3F;
      if F >= $3C then
        F := ((Op shr 4) and $7C) or (Op and 3);
      // (EmitRegisterUpper's operations.)
      if FVectorMemorySafe and (PS2RegisterMathNative(vrmAdd) <> nil) and
        ((F <= $0F) or ((F >= $18) and (F <= $1C)) or (F in [$1E, $20..$2A, $2C, $2D])) then
      begin
        if FMacroJit = nil then
          FMacroJit := CreateJitAsm(1024 * 1024);
        if (FMacroJit <> nil) and FMacroJit.HasVectors and FMacroJit.Room(4096) then
          Code := CompileMacro(Op);
      end;
      FMacroMap.Add(Op, Code);
    end;
    Slot.Op := Op;
    Slot.Code := Code;
  end;
  Result := Slot.Code;
  if Result = Interpreted then
    Result := nil;
end;

function TPS2VUCore.MacroNative(Op: Cardinal): Boolean;
begin
  var Code := MacroCode(Op);
  if Code = nil then
    Exit(False);
  if not FMacroMathKnown then
    CheckMath;
  FMacroJit.Invoke(Code, NativeUInt(Self), 0, 0, 0);
  Result := True;
end;

procedure TPS2VUCore.EmitMacroOperation(Op: Cardinal);
begin
  var J := FJit;
  // The register written: fd, or ACC for the ACC forms.
  var Reg := Integer((Op shr 6) and 31);
  if (Op and $3F) >= $3C then
    Reg := 32;
  var Lanes: Byte := 0;
  for var K := 0 to 3 do
    if ((Op shr 21) and FieldBit(K)) <> 0 then
      Lanes := Lanes or (Byte(1) shl K);
  FAllowVectorResult := True;
  if not EmitRegisterUpper(Op) then
    raise EInvalidOpException.Create('VU macro: no register arithmetic');
  if FKeepWriteBack then
  begin
    if (Reg > 0) and (Lanes <> 0) then
      EmitStoreVF(Reg, jv0, Lanes);
  end
  else if Reg = 32 then
    J.VectorStore(JMem(jrSelf, Integer(NativeInt(@S.ACC) - NativeInt(Self))), jv0, Lanes)
  else if Reg > 0 then
    J.VectorStore(JMem(jrS0, Reg * 16), jv0, Lanes);
end;

function TPS2VUCore.MacroBatchCode(const Ops: array of Cardinal; out Count: Integer): PPS2VUMacroBatch;
begin
  Result := nil;
  Count := 0;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  // First establish that every operation takes the original native route.
  // The separate arena cannot exhaust the ordinary per-op macro cache.
  while (Count < Length(Ops)) and (Count < 32) do
  begin
    if MacroCode(Ops[Count]) = nil then
      Break;
    Inc(Count);
  end;
  if Count < 4 then
    Exit;
  var Key: string;
  SetLength(Key, Count * 2);
  Move(Ops[0], Key[1], Count * SizeOf(Cardinal));
  if FMacroBatches = nil then
    FMacroBatches := TDictionary<string, PPS2VUMacroBatch>.Create;
  if FMacroBatches.TryGetValue(Key, Result) then
    Exit;
  if FMacroBatchJit = nil then
    FMacroBatchJit := CreateJitAsm(4 * 1024 * 1024);
  if (FMacroBatchJit = nil) or not FMacroBatchJit.HasVectors or not FMacroBatchJit.Room(4096 * Count) then
    Exit;
  var Saved := FJit;
  FJit := FMacroBatchJit;
  try
    var J := FJit;
    FEmitMacroFlags := True;
    J.ForgetLabels;
    J.Align(16);
    var Code := J.Here;
    J.Enter;
    J.Move(jw64, JS0, JMem(jrSelf, Integer(NativeInt(@FVF) - NativeInt(Self))));
    J.Move(jw32, JS1, JImm(0));
    var Prefix := PS2VectorAVX512 and (Count >= 4);
    var Done := J.NewLabel;
    var Regular := J.NewLabel;
    // Short independent batches do not repay the ABI save/restore cost.
    var Keeping := (Count >= 8) and PS2VectorAVX512 and (J.VectorKeepCount >= 4);
    var Stops: array[0..31] of TJitLabel;
    var DirtyAt: array[0..31, 0..3] of Integer;
    for var Pass := Ord(Prefix) downto 0 do
    begin
      if Pass = 1 then
        J.Branch(jcBelow, jw8, JMem(jrSelf, Integer(NativeInt(@S.Status) - NativeInt(Self))), JImm($C0), Regular)
      else
        J.Bind(Regular);
      if Keeping then
      begin
        KeepStart(4);
        FKeepWriteBack := True;
      end;
      for var K := 0 to Count - 1 do
      begin
        FEmitMacroPrefix := (Pass = 1) and (K < Count - 1);
        EmitMacroOperation(Ops[K]);
        Stops[K] := J.NewLabel;
        if Keeping then
          for var Slot := 0 to 3 do
          begin
            DirtyAt[K, Slot] := -1;
            if (FKeepDirty and (Cardinal(1) shl Slot)) <> 0 then
              DirtyAt[K, Slot] := FKeptReg[Slot];
          end;
        J.Branch(jcNe, jw8, JMem(jrCtx, 0), JImm(0), Stops[K]);
      end;
      if Keeping then
        KeepStart(0);
      J.Move(jw32, JT0, JImm(0));
      J.Jump(Done);
      for var K := 0 to Count - 1 do
      begin
        J.Bind(Stops[K]);
        if (Pass = 1) and (K < Count - 1) then
        begin
          // Neither masked stores nor the register cache overwrite jv0.
          // Rebuild the ordered MAC for the last operation actually issued.
          J.Move(jw32, JT0, JS2);
          EmitRegisterFlags((Ops[K] shr 21) and 15, -1);
        end;
        if Keeping then
          for var Slot := 0 to 3 do
            if DirtyAt[K, Slot] >= 0 then
              J.VectorStoreKept(VFOperand(DirtyAt[K, Slot]), Slot);
        J.Move(jw32, JT0, JImm(K + 1));
        J.Jump(Done);
      end;
    end;
    J.Bind(Done);
    J.Move(jw32, JT2, JT0);
    J.Move(jw32, JT1, JS1);
    EmitMACGroups;
    J.Shift(jsShl, jw32, jrT1, 6);
    J.Alu(jaOr, jw32, JMem(jrSelf, Integer(NativeInt(@S.Status) - NativeInt(Self))), JT1);
    J.Move(jw32, JT3, JS2);
    J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@S.MAC) - NativeInt(Self))), JT3);
    EmitStatus;
    J.Leave(JT2);
    J.ForgetLabels;
    J.Flush;
    New(Result);
    Result.Code := Code;
    Result.Core := Self;
    Result.Keeping := Keeping;
    try
      FMacroBatches.Add(Key, Result);
    except
      Dispose(Result);
      raise;
    end;
  finally
    FKeepCount := 0;
    FKeepDirty := 0;
    FKeepWriteBack := False;
    FEmitMacroPrefix := False;
    FEmitMacroFlags := False;
    FJit := Saved;
  end;
{$ENDIF}
end;

function TPS2VUCore.CompileMacro(Op: Cardinal): Pointer;
begin
  // (The emitters write into FJit.)
  var Saved := FJit;
  FJit := FMacroJit;
  try
    var J := FJit;
    J.ForgetLabels;
    J.Align(16);
    Result := J.Here;
    J.Enter;
    J.Move(jw64, JS0, JMem(jrSelf, Integer(NativeInt(@FVF) - NativeInt(Self))));
    EmitMacroOperation(Op);
    J.Leave(JImm(0));
    J.ForgetLabels;
    J.Flush;
  finally
    FJit := Saved;
  end;
end;
// A scheduled run with flag reads at PC found incoming queues it was not
// compiled for: its version is dropped, to be compiled again for those as
// well as Queues (once: then it takes the general path, see EmitFast).

procedure TPS2VUCore.NoteQueues(PC: Cardinal; Queues, BlockIndex: Integer);
begin
  FPairs[(PC and FCodeMask) shr 3].QueueHint := Queues or $100;
  if (BlockIndex >= 0) and (BlockIndex < FBlockCount) and (FBlocks[BlockIndex].PC = PC) then
  begin
    // (For the block's words too: the pair's hint goes when another program
    // is uploaded here before the block is compiled again.)
    FBlockMap.Hints.AddOrSetValue(FBlocks[BlockIndex].Hash, Queues or $100);
    FBlocks[BlockIndex].PC := Cardinal(-1);
  end;
end;

// One pair the general way, at PC (in the block being compiled).
procedure TPS2VUCore.EmitGeneral(PC: Cardinal; Done, Stale: TJitLabel);
begin
  var J := FJit;
  if FIndex = 1 then
    J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).CarryKnown))), JImm(0));
  ProfileMark('guards');
  var LowerOp := PCardinal(FCode + PC)^;
  var UpperOp := PCardinal(FCode + PC + 4)^;
  var P := DecodedPair(PC, LowerOp, UpperOp);
  // Guard every pair, not just the block entry. A callback can replace
  // code while a block is running, and a small budget may end anywhere.
  J.Move(jw8, JT0, JMem(jrSelf, Integer(NativeInt(@S.Running) - NativeInt(Self))));
  J.Branch(jcEq, jw32, JT0, JImm(0), Done);
  J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count))));
  J.Branch(jcGe, jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Limit))), Done);
  J.Move(jw32, JT0, JMem(jrSelf, Integer(NativeInt(@S.TPC) - NativeInt(Self))));
  J.Alu(jaAnd, jw32, JT0, JImm(FCodeMask));
  J.Branch(jcNe, jw32, JT0, JImm(PC), Done);
  J.Move(jw64, JT0, JMem(jrSelf, Integer(NativeInt(@FCode) - NativeInt(Self))));
  // Both little-endian pairs (program RAM and the decoded record)
  // have lower and upper adjacent. Reuse a single constant for both.
  J.Move(jw64, JT2, JImm(Int64(UInt64(LowerOp) or (UInt64(UpperOp) shl 32))));
  J.Branch(jcNe, jw64, JMem(jrT0, Integer(PC)), JT2, Stale);
  J.Move(jw64, JT1, JImm(NativeInt(P)));
  // Another block may have decoded this address since this one was
  // compiled. Its cached hazard/flag metadata must agree as well.
  J.Branch(jcNe, jw64, JMem(jrT1, Integer(NativeUInt(@PPS2VUPair(nil).Lower))), JT2, Stale);
  J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).PC))), JImm(PC));
  J.Move(jw64, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Pair))), JT1);
  ProfileMark('prepare');
  EmitPrepare(P^);
  EmitPair(P^);
  EmitFinish(P^);
end;

// The block starting at PC as the code memory has it now (its pairs, their
// hash with the address) and the version compiled for exactly that which is
// kept (nil: none).
function TPS2VUCore.FindBlock(PC: Cardinal; out Block: TPS2VUCompiledBlock; out Hash: UInt64): Pointer;
begin
  Result := nil;
  Block := Default(TPS2VUCompiledBlock);
  Block.PC := PC;
  Hash := UInt64(PC);
  var Address := PC;
  var EndAfterPair := False;
  var PairLimit := PS2VUBlockPairs;
  if FIndex = 0 then
    PairLimit := 32
  else if PS2VectorAVX512 then
    PairLimit := PS2VUPlanPairs;
  for var K := 0 to PairLimit - 1 do
  begin
    var Lo := PCardinal(FCode + Address)^;
    var Hi := PCardinal(FCode + Address + 4)^;
    // (A DIV/SQRT/RSQRT pair may end it, see QPair.)
    var QLast := (K > 0) and not EndAfterPair and not FastPair(Lo, Hi) and QPair(Lo, Hi);
    if (K > 0) and not EndAfterPair and not FastPair(Lo, Hi) and not QLast then
      Break;
    Block.Words[K * 2] := Lo;
    Block.Words[K * 2 + 1] := Hi;
    Inc(Block.PairCount);
    Hash := ((Hash shl 7) or (Hash shr 57)) xor Lo;
    Hash := ((Hash shl 11) or (Hash shr 53)) xor Hi;
    // Cached native guards also consult the decoded metadata. Refresh it
    // on a version hit exactly as a fresh compilation would.
    DecodedPair(Address, Lo, Hi);
    if EndAfterPair or QLast then
      Break;
    EndAfterPair := (Hi and $40000000) <> 0;
    if (Hi and $80000000) = 0 then
      EndAfterPair := EndAfterPair or ((Lo shr 25) in [$20, $21, $24, $25, $28, $29, $2C..$2F]);
    if (K = 0) and not EndAfterPair and not FastPair(Lo, Hi) then
      Break;
    Address := (Address + 8) and FCodeMask;
  end;
  var Version: Integer;
  if FBlockMap.TryGetValue(Hash, Version) then
    while Version >= 0 do
    begin
      var Cached: PPS2VUCompiledBlock := @FBlocks[Version];
      if (Cached.PC = PC)
        and (Cached.PairCount = Block.PairCount)
        and CompareMem(@Cached.Words, @Block.Words, Block.PairCount * 8) then
      begin
        PublishBody(Cached^, Version);
        Inc(FJitCacheHits);
        Exit(Cached.Native);
      end;
      Version := Cached.Next;
    end;
end;

// (Apart from Run: its frame stays small.)
function TPS2VUCore.CachedBlock(PC: Cardinal): Pointer;
begin
  var Block: TPS2VUCompiledBlock;
  var Hash: UInt64;
  Result := FindBlock(PC, Block, Hash);
end;

// Admit an edge only when the ordinary first block ends in a conditional
// branch whose sources are not written in its prefix. The observed image
// suggests a trace; the live predicate and both code ranges guard execution.
function TPS2VUCore.DiamondShape(const Head: TPS2VUCompiledBlock; out Shape: TDiamondPlan): Boolean;
begin
  Result := False;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  if (Head.PairCount < 5)
    or (Head.PairCount > DiamondPairLimit - 4)
    or (Head.Words[2 * (Head.PairCount - 2)] shr 25 <> $2D)
    or (Head.PC > FCodeMask + 1 - DiamondPairLimit * 8) then
    Exit;
  var Window: array[0..DiamondPairLimit * 2 - 1] of Cardinal;
  Move((FCode + Head.PC)^, Window, SizeOf(Window));
  Result := TryPlanDiamond(Window, Shape) and (Shape.SignBranch + 2 = Head.PairCount);
{$ENDIF}
end;

// A normal scheduled head retires the load, first branch and its delay
// slot. The sign chooses a scheduled mid+tail from its actual live TPC.
function TPS2VUCore.EmitDiamond(const Head: TPS2VUCompiledBlock; const HP: TPS2VUFastPlan; const Shape: TDiamondPlan; Regular, Chain: TJitLabel): Boolean;
var
  Mid: TPS2VUCompiledBlock;
  MD: array[0..PS2VUBlockPairs - 1] of TPS2VUPair;
  MP: TPS2VUFastPlan;
begin
  var J := FJit;
  var Select := J.NewLabel;
  var Negative := J.NewLabel;
  var Positive := J.NewLabel;
  EmitFast(Head, HP, Regular, Regular, Regular, Select);
  J.Bind(Select);
  J.Branch(jcNe, jw32, JMem(jrS3, 0), JImm(0), Chain);
  J.Move(jw32, JT0, JMem(jrS3, Shape.SelectorVI * 4));
  J.Shift(jsShl, jw32, jrT0, 16);
  J.Branch(jcLt, jw32, JT0, JImm(0), Negative);
  J.Branch(jcGt, jw32, JT0, JImm(0), Positive);
  Result := False;
  for var Arm := 0 to 2 do
  begin
    if Arm = 1 then
      J.Bind(Negative)
    else if Arm = 2 then
      J.Bind(Positive);
    var Start := Shape.SignBranch + 2 + Ord(Arm = 2);
    Mid := Default(TPS2VUCompiledBlock);
    Mid.PC := Head.PC + Cardinal(Start * 8);
    Mid.PairCount := Shape.NonzeroBranch + 2 - Start;
    Mid.Hash := Mid.PC;
    for var K := 0 to Mid.PairCount - 1 do
    begin
      var AtPC := Mid.PC + Cardinal(K * 8);
      var Lo := PCardinal(FCode + AtPC)^;
      var Hi := PCardinal(FCode + AtPC + 4)^;
      Mid.Words[2 * K] := Lo;
      Mid.Words[2 * K + 1] := Hi;
      Mid.Hash := ((Mid.Hash shl 7) or (Mid.Hash shr 57)) xor Lo;
      Mid.Hash := ((Mid.Hash shl 11) or (Mid.Hash shr 53)) xor Hi;
      MD[K] := Default(TPS2VUPair);
      DecodePair(MD[K], Lo, Hi);
    end;
    if PlanFast(Mid, MP, @MD[0]) and EmitRegion(Mid, MP, Chain, Chain, Arm, @MD[0]) then
      Result := True;
    J.Jump(Chain);
  end;
end;

function TPS2VUCore.EmitRegion(const Head: TPS2VUCompiledBlock; const HP: TPS2VUFastPlan; Regular, Chain: TJitLabel; Arm: Integer; Decoded: PPS2VUPair): Boolean;
var
  T: TPS2VURegionPlan;
  All, Tail: TPS2VUCompiledBlock;
  Joint: TPS2VUFastPlan;

  function Plain(Lo, Hi: Cardinal): Boolean;
  begin
    Result :=
      FastPair(Lo, Hi)
      and not (((Hi and $3F) >= $3C) and ((((Hi shr 4) and $7C) or (Hi and 3)) = $1F))
      and (((Hi and $80000000) <> 0) or not ((Lo shr 25) in [$10..$1C]));
  end;

begin
  Result := False;
  if not VURegionEnabled
    or (FIndex <> 1)
    or not FVectorMemorySafe
    or (Head.PairCount < 4)
    or (Head.PairCount > PS2VUBlockPairs - 4)
    or (UInt64(Head.PC) + Cardinal(Head.PairCount * 8) > UInt64(FCodeMask) + 1) then
    Exit;
  var Last := Head.PairCount - 2;
  var Branch := Head.Words[2 * Last];
  var Group := Branch shr 25;
  if not IsBranch(Branch, Head.Words[2 * Last + 1]) or not (Group in [$28, $29, $2C..$2F]) then
    Exit;
  var A := Integer((Branch shr 11) and 15);
  var B := Integer((Branch shr 16) and 15);
  if (Group <> $29) or (B <> 0) then
    Exit;
  T.Arm := Arm;
  All := Head;
  for var I := 0 to Head.PairCount - 1 do
  begin
    var L := Head.Words[2 * I];
    var H := Head.Words[2 * I + 1];
    if not Plain(L, H) or ((H and $40000000) <> 0) or ((I <> Last) and IsBranch(L, H)) then
      Exit;
    if I < Last then
    begin
      var W := VIWritten(L, H);
      if ((H and $80000000) = 0)
        and ((L and $8000003C) = $8000003C)
        and ((((L shr 4) and $7C) or (L and 3)) in [$68, $69]) then
        W := Integer((L shr 16) and 15);
      if (W > 0) and ((W = A) or ((Group in [$28, $29]) and (W = B))) then
        Exit;
    end;
    T.Decoded[I] := Decoded[I];
  end;
  var Imm := Integer(Branch and $7FF);
  if Imm >= $400 then
    Dec(Imm, $800);
  var Target := Cardinal(Integer(Head.PC) + 8 * (Last + 1 + Imm)) and FCodeMask;
  var HeadEnd := Head.PC + Cardinal(Head.PairCount * 8);
  if Target = (HeadEnd and FCodeMask) then
    Exit;
  if Arm = 0 then
    Target := HeadEnd and FCodeMask;
  T.Split := Head.PairCount;
  T.Target := Target;
  T.Head := HP;
  Tail := Default(TPS2VUCompiledBlock);
  Tail.PC := Target;
  var Ends := False;
  var Complete := False;
  var TailHash := UInt64(Target);
  for var I := 0 to PS2VUBlockPairs - Head.PairCount - 1 do
  begin
    var PC := Target + Cardinal(I * 8);
    if (PC > FCodeMask - 7) or ((PC >= Head.PC) and (PC < HeadEnd)) then
      Exit;
    var L := PCardinal(FCode + PC)^;
    var H := PCardinal(FCode + PC + 4)^;
    if not Plain(L, H) then
      Exit;
    if Ends and IsBranch(L, H) then
      Exit;
    Tail.Words[2 * I] := L;
    Tail.Words[2 * I + 1] := H;
    Inc(Tail.PairCount);
    TailHash := ((TailHash shl 7) or (TailHash shr 57)) xor L;
    TailHash := ((TailHash shl 11) or (TailHash shr 53)) xor H;
    var N := T.Split + I;
    All.Words[2 * N] := L;
    All.Words[2 * N + 1] := H;
    T.Decoded[N] := Default(TPS2VUPair);
    DecodePair(T.Decoded[N], L, H);
    if Ends then
    begin
      Complete := True;
      Break;
    end;
    Ends := IsBranch(L, H) or ((H and $40000000) <> 0);
  end;
  if not Complete or (Tail.PairCount < 4) then
    Exit;
  Inc(All.PairCount, Tail.PairCount);
  if not PlanFast(Tail, T.Tail, @T.Decoded[T.Split]) or not PlanFast(All, Joint, @T.Decoded[0]) then
    Exit;
  var HeadClocks := HP.Issue[T.Split - 1] + 1;
  for var I := 0 to Tail.PairCount - 1 do
    if Joint.Issue[T.Split + I] <> HeadClocks + T.Tail.Issue[I] then
      Exit;
  // A complete fast+fast trace needs a compatible live tail and the ordinary
  // root/exit history. This prototype leaves congested code arenas alone.
  if Length(FBlockMap.Regions) = 0 then
    SetLength(FBlockMap.Regions, PS2VUMaxBlocks * 6);
  var Info: PPS2VURegionKey := @FBlockMap.Regions[FBlockCount * 6 + 2 * Arm];
  var MidInfo: PPS2VURegionKey := @FBlockMap.Regions[FBlockCount * 6 + 2 * Arm + 1];
  MidInfo.Peer := nil;
  MidInfo.Target := Head.PC;
  MidInfo.Count := Head.PairCount;
  MidInfo.Hash := Head.Hash;
  Info.Peer := nil;
  Info.Target := Target;
  Info.Count := Tail.PairCount;
  Info.Hash := TailHash;
  var J := FJit;
  // No handoff, trace-window write, exceptional float exit or partial
  // budget may expose the eliminated boundary. All declines precede effects.
  J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count))));
  J.Alu(jaAdd, jw64, JT0, JImm(All.PairCount + 64));
  J.Move(jw32, JT1, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Limit))));
  J.Branch(jcAbove, jw64, JT0, JT1, Regular);
  J.Branch(jcNe, jw8, JMem(jrSelf, Integer(NativeInt(@FKickPending) - NativeInt(Self))), JImm(0), Regular);
  J.Branch(jcNe, jw32, JMem(jrSelf, Integer(NativeInt(@FJitLazyMAC) - NativeInt(Self))), JImm(0), Regular);
  // The earlier head actually retired, including the first delayed branch.
  // Validate just the successor dependencies that can still stall at its
  // own entry. All normal writes in the mid are already in the joint plan.
  J.Call(@TPS2VUCore.RegionHorizon, [JSelf, JCtx]);
  J.Branch(jcEq, jw32, JT0, JImm(0), Regular);
  J.Move(jw64, JT0, JMem(jrSelf, Integer(NativeInt(@S.Cycles) - NativeInt(Self))));
  J.Alu(jaAdd, jw64, JT0, JImm(HeadClocks));
  for var R := 1 to 31 do
    for var K := 0 to 3 do
      if (T.Tail.ReadAt[R, K] >= 0) and (T.Tail.ReadAt[R, K] < 3) then
        J.Branch(jcGt, jw64, JMem(jrSelf, Integer(NativeInt(@FReady[R, K]) - NativeInt(Self))), JT0, Regular);
  // A stale/missing dispatch target must get the same opportunity to
  // decode/compile as on the ordinary path. Rebind only to identical words.
  J.Move(jw64, JT0, JMem(jrSelf, Integer(NativeInt(@FBodies) - NativeInt(Self))));
  J.Move(jw64, JT0, JMem(jrT0, Integer(Head.PC shr 3) * SizeOf(Pointer)));
  J.Branch(jcEq, jw64, JT0, JImm(0), Regular);
  J.Move(jw64, JT1, JImm(NativeInt(MidInfo)));
  var MidBound := J.NewLabel;
  J.Branch(jcEq, jw64, JT0, JMem(jrT1, 0), MidBound);
  J.Call(@TPS2VUCore.RegionPeer, [JSelf, JT1, JT0]);
  J.Branch(jcEq, jw32, JT0, JImm(0), Regular);
  J.Bind(MidBound);
  J.Move(jw64, JT0, JMem(jrSelf, Integer(NativeInt(@FBodies) - NativeInt(Self))));
  J.Move(jw64, JT0, JMem(jrT0, Integer(Target shr 3) * SizeOf(Pointer)));
  J.Branch(jcEq, jw64, JT0, JImm(0), Regular);
  J.Move(jw64, JT1, JImm(NativeInt(Info)));
  var Bound := J.NewLabel;
  J.Branch(jcEq, jw64, JT0, JMem(jrT1, 0), Bound);
  J.Call(@TPS2VUCore.RegionPeer, [JSelf, JT1, JT0]);
  J.Branch(jcEq, jw32, JT0, JImm(0), Regular);
  J.Bind(Bound);

  EmitFast(All, Joint, Regular, Regular, Regular, Chain, @T);
  Result := True;
end;

function TPS2VUCore.RegionPeer(Info: PPS2VURegionKey; Actual: Pointer): NativeUInt;
begin
  Result := 0;
  var I: Integer;
  if FBlockMap.TryGetValue(Info.Hash, I) then
    while I >= 0 do
    begin
      var B: PPS2VUCompiledBlock := @FBlocks[I];
      if (B.PC = Info.Target)
        and (B.PairCount = Info.Count)
        and (B.Body = Actual)
        and CompareMem(@B.Words, FCode + Info.Target, B.PairCount * 8) then
      begin
        Info.Peer := Actual;
        Exit(1);
      end;
      I := B.Next;
    end;
end;

// Ordinary scheduled entries need a full trace or a restored result beyond
// their three-cycle input horizon to take the existing general native path.
procedure TPS2VUCore.RefreshFastGate;
begin
  FFastGate := NativeUInt(Pointer(RunTrace));
  if FBlockMap.RestoredDeadline <> 0 then
  begin
    if S.Cycles < FBlockMap.RestoredDeadline then
      FFastGate := 1
    else
      FBlockMap.RestoredDeadline := 0;
  end;
end;

function TPS2VUCore.RegionHorizon(Run: PPS2VURun): NativeUInt;
begin
  Result := 0;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  if (S.Cycles < 0) or (Run.Limit < 1) or (S.Cycles > High(Int64) - Int64(Run.Limit) * 4 - 4) then
    Exit;
  if (ReadHostMXCSR and $1F80) = $1F80 then
    Result := 1;
{$ENDIF}
end;

// Both dispatch paths belong to the same code version. Retire them
// together so a scheduled successor never needs a second table lookup.
procedure TPS2VUCore.ClearBody(Slot: Cardinal);
begin
  FBodies[Slot] := nil;
  FBlockMap.FastEntries[Slot].Entry := nil;
  FBlockMap.FastEntries[Slot].Body := nil;
  FBlockMap.FastEntries[Slot].Generation := -1;
  FBlockMap.FastEntries[Slot].InputOffset := 0;
end;

procedure TPS2VUCore.PublishBody(const Block: TPS2VUCompiledBlock; Index: Integer);
begin
  var Slot := Block.PC shr 3;
  var Entry: PPS2VUFastEntry := @FBlockMap.FastEntries[Slot];
  FBodies[Slot] := Block.Body;
  Entry.Body := Block.Body;
  Entry.MinBudget := Block.PairCount + Length(LoopTrace);
  Entry.EarlyReads := Block.EarlyReads;
  Entry.InputOffset := Block.InputOffset;
  // Keep the version index for revalidation, but let a hot successor
  // compare the stamp without following another pointer.
  if (Index >= 0) and (Index < PS2VUMaxBlocks) and (Index <= High(SmallInt)) and (Index < Length(FBlockGens)) then
  begin
    Entry.Generation := Index;
    Entry.CodeGen := FBlockGens[Index];
    Entry.Entry := Block.FastEntry;
  end
  else
  begin
    Entry.Generation := -1;
    Entry.Entry := nil;
  end;
end;

{$IF NOT (DEFINED(MSWINDOWS) AND DEFINED(CPUX64))}
// Enter the very same scheduled body as the ordinary native successor.
// The caller is a completed fast run leaving no pending VF results and
// valid ordered flag queues. No cold block or alternate region is used.
function TPS2VUCore.FastSuccessor(Run: PPS2VURun): Pointer;
begin
  Result := nil;
  if not FUseJit or not S.Running or S.BranchPending or S.EndPending or FKickPending or (FFastGate <> 0) then
    Exit;
  var PC := S.TPC and FCodeMask;
  if (PC and 7) <> 0 then
    Exit;
  var Slot := PC shr 3;
  var Entry := FBlockMap.FastEntries[Slot];
  if (Entry.Entry = nil) or (Entry.Body <> FBodies[Slot]) or (Run.Limit - Run.Count < Entry.MinBudget) then
    Exit;
  if (Entry.Generation < 0) or (FBlockGens[Entry.Generation] <> FCodeGen) then
    Exit;
  Result := Entry.Entry;
end;

{$ELSE}
// A separate jump site per predecessor keeps unrelated successor histories
// apart. Only the table slot is constant, never the code it points to.
procedure TPS2VUCore.EmitFastSuccessor(const Block: TPS2VUCompiledBlock; Pending: Cardinal; Recheck: Boolean; Chain, Done: TJitLabel);

  function M(Address: Pointer): TJitOp;
  begin
    Result := JMem(jrSelf, Integer(NativeInt(Address) - NativeInt(Self)));
  end;

begin
  var J := FJit;
  ProfileMark('fast-successor');
  var Last := (Block.PairCount - 1) * 2;
  var Branch := Block.Words[Last - 2];
  var Group := Branch shr 25;
  if (Block.Words[Last - 1] and $80000000) <> 0 then
    Group := 0;
  // A delay pair can start another branch or end the program. A loop
  // replay can retire more than this block and leave a different PC.
  Recheck := Recheck or not FVectorMemorySafe or (Block.PC and 7 <> 0) or (FCodeMask <> $3FFF);
  var DynamicPC := Recheck or (Group in [$24, $25, $28, $29, $2C..$2F]);
  if Recheck then
  begin
    J.Branch(jcNe, jw8, M(@S.Running), JImm(1), Chain);
    J.Branch(jcNe, jw8, M(@S.BranchPending), JImm(0), Chain);
    J.Branch(jcNe, jw8, M(@S.EndPending), JImm(0), Chain);
    J.Move(jw32, JT0, M(@S.TPC));
    J.Alu(jaAnd, jw32, JT0, JImm(FCodeMask));
    J.BranchTest(jcNe, jw32, JT0, JImm(7), Chain);
  end
  else
  begin
    if (((Block.Words[Last - 1] or Block.Words[Last + 1]) and $40000000) <> 0)
      or IsBranch(Block.Words[Last], Block.Words[Last + 1]) then
    begin
      J.Jump(Chain);
      Exit;
    end;
    // EmitBody leaves the resolved PC in T0, including both outcomes of
    // conditional branches. Unconditional and sequential PCs are fixed.
    if not DynamicPC then
    begin
      var Next := Integer(Block.PC) + Block.PairCount * 8;
      if Group in [$20, $21] then
        Inc(Next, (SignExt11(Branch) - 1) * 8);
      J.Move(jw64, JT1, JImm(Int64(NativeUInt(@FBlockMap.FastEntries[(Next and $3FFF) shr 3]))));
    end;
  end;
  if DynamicPC then
  begin
    J.Shift(jsShl, jw64, jrT0, 2); // 32-byte entry per eight-byte pair
    J.Move(jw64, JT1, JImm(Int64(NativeUInt(@FBlockMap.FastEntries[0]))));
    J.Alu(jaAdd, jw64, JT1, JT0);
  end;
  // No callback can change the code between here and the jump.
  var Ordinary := J.NewLabel;
  J.Move(jw64, JT2, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).Entry))));
  J.Move(jw32, JT4, M(@FCodeGen));
  J.Move(jw32, JT3, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Limit))));
  // A scheduled entry already proved the trace and restore gates.
  // The console packet sink cannot change either gate or disable JIT.
  var CheckRun := J.NewLabel;
  var RunOK := J.NewLabel;
  J.Branch(jcEq, jw8, M(@FPostOnly), JImm(0), CheckRun);
  J.Bind(RunOK);
  J.BranchTest(jcEq, jw64, JT2, JT2, Ordinary);
  // Direct exits arrive from EmitBody with the new cycle in S1 and
  // the retired count in T5. A replay may bypass that epilogue.
  if Recheck then
    J.Alu(jaSub, jw32, JT3, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count))))
  else
    J.Alu(jaSub, jw32, JT3, JT5);
  J.Branch(jcLt, jw32, JT3, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).MinBudget))), Ordinary);
  J.Branch(jcNe, jw32, JT4, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).CodeGen))), Ordinary);
  if Recheck then
    J.Move(jw64, JS1, M(@S.Cycles));
  var CheckVF := J.NewLabel;
  if Pending <> 0 then
    J.BranchTest(jcNe, jw32, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).EarlyReads))), JImm(Integer(Pending)), CheckVF);
  J.JumpIndirect(JT2);

  // The mask can only disprove the fast link. Keep every live VF
  // deadline test, but reuse the other entry checks already made here.
  // A zero offset selects the ordinary body.
  if Pending <> 0 then
  begin
    J.Bind(CheckVF);
    J.LoadLow16(jrT0, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).InputOffset))));
    J.Alu(jaAdd, jw64, JT0, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).Body))));
    J.JumpIndirect(JT0);
  end;

  J.Bind(CheckRun);
  J.Branch(jcEq, jw8, M(@FUseJit), JImm(0), Done);
  J.Branch(jcNe, jw8, M(@FKickPending), JImm(0), Ordinary);
  J.Branch(jcEq, jw64, M(@FFastGate), JImm(0), RunOK);

  // The slot also carries the ordinary body. Its full entry guards run
  // on a hazard, a short budget or a stale version, just as at Chain.
  J.Bind(Ordinary);
  J.Move(jw64, JT0, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).Body))));
  J.BranchTest(jcEq, jw64, JT0, JT0, Done);
  J.JumpIndirect(JT0);
end;
{$ENDIF}

function MakePollPath(var Path: TVUPollPath; Code: PByte; Limit, PC: Cardinal): Boolean; forward;

function TPS2VUCore.CompileBlock(PC: Cardinal): Pointer;
const
  ProbePairs = 8;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}

  function PollCode(const Head: TPS2VUCompiledBlock; Original, Done: TJitLabel): Pointer;
  var
    Combined, Tail: TPS2VUCompiledBlock;
    Pairs: array[0..31] of TPS2VUPair;
    Plan, Rest: TPS2VUFastPlan;
    Path: TVUPollPath;
  begin
    Result := nil;
    if (FIndex <> 0) or not FVectorMemorySafe or (Head.PairCount <> 2)
      or ((Head.Words[0] and $FFF0F800) <> $50000000) or (FCodeMask <> $FFF)
      or not MakePollPath(Path, FCode, FCodeMask, Head.PC) or (Path.Guard < 0)
      or (Path.Pairs > Length(Pairs)) or (Path.Pairs < 18) then
      Exit;
    // LeavePoll guarantees the first conditional falls through. Its
    // upper operation and both halves of the delay slot still execute.
    Combined := Head;
    Combined.PairCount := Path.Pairs;
    Move(Path.Code, Combined.Words, Path.Pairs * 8);
    for var I := 0 to Path.Pairs - 1 do
      DecodePair(Pairs[I], Combined.Words[I * 2], Combined.Words[I * 2 + 1]);
    DecodePair(Pairs[0], $8000033C, Combined.Words[1]);
    Tail := Combined;
    Inc(Tail.PC, 16);
    Dec(Tail.PairCount, 2);
    Move(Combined.Words[4], Tail.Words, Tail.PairCount * 8);
    if not PlanFast(Combined, Plan, @Pairs[0]) or not PlanFast(Tail, Rest, @Pairs[2])
      or (Plan.Issue[1] <> 1) or (DividerLatency(Combined.Words[2], Combined.Words[3]) <> 0) then
      Exit;
    // A cross-block VF dependency would otherwise change which ordinary
    // pairs need stalls or a scalar fallback. Keep those schedules intact.
    for var I := 0 to Tail.PairCount - 1 do
      if Plan.Issue[I + 2] <> Rest.Issue[I] + 2 then
        Exit;
    var J := FJit;
    J.Align(16);
    Result := J.Here;
    J.Enter;
    J.Move(jw64, JS0, JMem(jrSelf, Integer(NativeInt(@FVF) - NativeInt(Self))));
    J.Move(jw64, JS3, JMem(jrSelf, Integer(NativeInt(@FVI) - NativeInt(Self))));
    J.Move(jw64, JS2, JMem(jrSelf, Integer(NativeInt(@FData) - NativeInt(Self))));
    EmitFrameZero;
    J.Branch(jcEq, jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).DrainPoll))), JImm(0), Original);
    J.Branch(jcNe, jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count))), JImm(0), Original);
    J.Branch(jcNe, jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Limit))), JImm(Path.Pairs), Original);
    J.Move(jw64, JT0, JMem(jrSelf, Integer(NativeInt(@FBodies) - NativeInt(Self))));
    J.Branch(jcEq, jw64, JMem(jrT0, Integer(Tail.PC)), JImm(0), Original);
    var Slot := @FBlockMap.FastEntries[Tail.PC shr 3];
    J.Move(jw64, JT0, JImm(NativeInt(Slot)));
    J.Move(jw32, JT1, JMem(jrSelf, Integer(NativeInt(@FCodeGen) - NativeInt(Self))));
    // VU0 refreshes the version stamp in the block table on a code
    // upload. The entry's CodeGen copy only tracks VU1 fast links.
    J.Branch(jcEq, jw64, JMem(jrT0, Integer(NativeUInt(@PPS2VUFastEntry(nil).Entry))), JImm(0), Original);
    J.LoadLow16(jrT2, JMem(jrT0, Integer(NativeUInt(@PPS2VUFastEntry(nil).Generation))));
    J.Branch(jcGe, jw32, JT2, JImm(PS2VUMaxBlocks), Original);
    J.Shift(jsShl, jw64, jrT2, 2);
    J.Alu(jaAdd, jw64, JT2, JMem(jrSelf, Integer(NativeInt(@FBlockGens) - NativeInt(Self))));
    J.Branch(jcNe, jw32, JMem(jrT2, 0), JT1, Original);
    EmitFast(Combined, Plan, Original, Original, Original, Done, nil, nil, nil, False, @Pairs[0]);
  end;

  // Fold the three possible read cycles into the existing 32-bit test.
  // A collision can only send a ready pair through the ordinary checks.
  function ReadBit(Reg, Cycle: Integer): Cardinal; inline;
  begin
    Result := Cardinal(1) shl ((Reg * 3 + Cycle) and 31);
  end;

{$ENDIF}
begin
  var Block: TPS2VUCompiledBlock;
  var Hash: UInt64;
  Result := FindBlock(PC, Block, Hash);
  if Result <> nil then
    Exit;
  if FJit = nil then
  begin
    var Bytes := PS2VUCodeBytes[FIndex and 1];
    if (FIndex = 0) and FVectorMemorySafe and PS2VectorAVX512 then
    begin
      FJit := CreateJitAsm(Bytes + 2 * 1024 * 1024);
      if FJit <> nil then
        FJit.ReserveAuxiliary(Bytes);
    end
    else if VURegionEnabled and (FIndex = 1) and FVectorMemorySafe then
    begin
      FJit := CreateJitAsm(Bytes + 32 * 1024 * 1024, True, PS2VectorAVX512);
      if FJit <> nil then
        FJit.ReserveAuxiliary(Bytes);
    end
    else
      FJit := CreateJitAsm(Bytes, (FIndex = 1) and FVectorMemorySafe, (FIndex = 1) and FVectorMemorySafe and PS2VectorAVX512);
  end;
  if FJit = nil then
    Exit;
  if not FJit.Room(PS2VUBlockPairs * 4096) or (FBlockCount >= PS2VUMaxBlocks) then
    ResetJit;
  var Hint: Integer;
  if FBlockMap.Hints.TryGetValue(Hash, Hint) then
    FPairs[PC shr 3].QueueHint := Hint;
  var J := FJit;
  Inc(FJitCompiles);
  FBlockMap.EmitTransfer := Default(TPS2VUTransfer);
  FBlockMap.PinZero := (FIndex = 1) and FVectorMemorySafe and (J.VectorStableKeepCount > 1);
  FEmitPC := -1;
  FEmitMACSrc := -1;
  FEmitStatusSrc := -1;
  FEmitClipSrc := -1;
  J.ForgetLabels;
  J.Align(16);
  Result := J.Here;
  ProfileMark('prologue');
  J.Enter;
  J.Move(jw64, JS0, JMem(jrSelf, Integer(NativeInt(@FVF) - NativeInt(Self))));
  J.Move(jw64, JS3, JMem(jrSelf, Integer(NativeInt(@FVI) - NativeInt(Self))));
  J.Move(jw64, JS2, JMem(jrSelf, Integer(NativeInt(@FData) - NativeInt(Self))));
  EmitFrameZero;
  var Done := J.NewLabel;
  var Stale := J.NewLabel;
  var EntryPC := PC;
  var Body := J.Here;
  var OrdinaryBody := Body;
  var Ordinary := J.NewLabel;
  J.Bind(Ordinary);
  var Slow := J.NewLabel;
  var Stall := J.NewLabel;
  var Chain := J.NewLabel;
  var Plan: TPS2VUFastPlan;
  var HasPlan := PlanFast(Block, Plan);
  var Loop: TPS2VUIndependentLoopPlan := nil;
  if HasPlan then
    Loop := FindIndependentLoop(Block);
  var FastOut := False;
  Block.EarlyReads := 0;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  var Pending: Cardinal := 0;
{$ENDIF}
  if HasPlan and (FIndex = 1) then
  begin
    var LastIssue := Plan.Issue[Block.PairCount - 1];
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    // At the next entry LastIssue + 1 cycles have elapsed. Incoming
    // writes are ready by cycle three. After only two cycles require a
    // successor with no early VF reads, even of registers we never wrote.
    FastOut := (LastIssue >= 3) or FVectorMemorySafe;
    if LastIssue < 2 then
      Pending := High(Cardinal);
{$ELSE}
    FastOut := LastIssue >= 3;
{$ENDIF}
    for var R := 1 to 31 do
    begin
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      for var K := 0 to 3 do
        if (Plan.ReadAt[R, K] >= 0) and (Plan.ReadAt[R, K] < 3) then
          Block.EarlyReads := Block.EarlyReads or ReadBit(R, Plan.ReadAt[R, K]);
      if (Plan.WriteAny[R] >= 0) and (Plan.WriteAny[R] > LastIssue - 3) then
      begin
        // A write at W lands at W + 4. The successor starts at
        // LastIssue + 1. Keep the full horizon for loop replay.
        var Ready := Plan.WriteAny[R] + 3 - LastIssue;
        if (Loop <> nil) or not FVectorMemorySafe then
          Ready := 3;
        for var T := 0 to Ready - 1 do
          Pending := Pending or ReadBit(R, T);
      end;
{$ELSE}
      if Plan.WriteAny[R] > LastIssue - 3 then
        FastOut := False;
{$ENDIF}
    end;
  end;
  var FastChain := J.NewLabel;
  FBlockMap.EmitFastEntry := nil;
  if HasPlan then
  begin
    var NextChain := Chain;
    if FastOut then
      NextChain := FastChain;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    if FastOut and (Loop = nil) then
    begin
      var Edge: TPS2VUFastExit;
      Edge.Pending := Pending;
      Edge.Chain := Chain;
      Edge.Done := Done;
      Edge.Inputs := nil;
      EmitFast(Block, Plan, Slow, Stall, Stale, NextChain, nil, Loop, @Edge);
      if (Edge.Inputs <> nil) and (NativeUInt(Edge.Inputs - OrdinaryBody) <= High(Word)) then
        Block.InputOffset := Word(Edge.Inputs - OrdinaryBody);
      FastOut := False;
    end
    else
{$ENDIF}
      EmitFast(Block, Plan, Slow, Stall, Stale, NextChain, nil, Loop);
    // An input still in the pipeline: the first pair alone the general way
    // (it waits for it, or a later pair does), then on to the successor
    // (scheduled again once ready).
    J.Bind(Stall);
    // VU1 can use the same single-pair fallback for a short budget or
    // pending branch. Recheck at the successor instead of generating a
    // second unrolled copy for every version of a long microprogram.
    if FIndex = 1 then
      J.Bind(Slow);
    EmitGeneral(PC, Done, Stale);
    if FIndex <> 1 then
      J.Jump(Chain);
  end;
  var FastEntry := FBlockMap.EmitFastEntry;
  if not HasPlan or (FIndex <> 1) then
  begin
    J.Bind(Slow);
    // VU0 probes start with 16 pairs, often with half of them left at a
    // straight block. Schedule a prefix and resume the ordinary checks
    // at its first unexecuted pair. Keep flag reads on the original path.
    var Resume: TJitLabel := -1;
    if HasPlan and (FIndex = 0) and (Block.PairCount > 16) and FVectorMemorySafe then
    begin
      var Short := Block;
      Short.PairCount := ProbePairs;
      var Eligible := True;
      for var I := 0 to ProbePairs - 1 do
        if ((Short.Words[2 * I + 1] and $80000000) = 0) and ((Short.Words[2 * I] shr 25) in [$10..$1C]) then
          Eligible := False;
      if Eligible and PlanFast(Short, Plan) then
      begin
        var General := J.NewLabel;
        Resume := J.NewLabel;
        EmitFast(Short, Plan, General, General, Stale, Resume, nil, nil, nil, True);
        J.Bind(General);
      end;
    end;
    var Last := False;
    for var K := 0 to Block.PairCount - 1 do
    begin
      var LowerOp := PCardinal(FCode + PC)^;
      var UpperOp := PCardinal(FCode + PC + 4)^;
      if (K = ProbePairs) and (Resume >= 0) then
        J.Bind(Resume);
      EmitGeneral(PC, Done, Stale);
      if Last then
        Break;
      // End after the delay pair of a branch or E-bit pair. Conditional
      // branches return to the dispatcher on either outcome.
      Last := (UpperOp and $40000000) <> 0;
      if (UpperOp and $80000000) = 0 then
        Last := Last or ((LowerOp shr 25) in [$20, $21, $24, $25, $28, $29, $2C..$2F]);
      PC := (PC + 8) and FCodeMask;
    end;
  end;
  // The general path can complete a kick with an observing callback.
  // Reload before rejoining a scheduled body in the same native frame.
  EmitFrameZero;
  J.Bind(Chain);
  if (Loop <> nil) and (Block.PC = Loop.TailPC) then
  begin
    J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count))));
    J.Branch(jcGe, jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).LoopCut))), Done);
  end;
  // Chain to a compiled successor without leaving the common native frame.
  // The successor runs all its running/budget/code guards. Nothing points
  // directly into cached code: invalidation clears this indirection table.
  ProfileMark('chain');
  J.Move(jw8, JT0, JMem(jrSelf, Integer(NativeInt(@FUseJit) - NativeInt(Self))));
  J.Branch(jcEq, jw32, JT0, JImm(0), Done);
  J.Move(jw32, JT0, JMem(jrSelf, Integer(NativeInt(@S.TPC) - NativeInt(Self))));
  // A VU pair and a 64-bit table entry occupy the same number of bytes.
  J.Alu(jaAnd, jw32, JT0, JImm(FCodeMask and not Cardinal(7)));
  if SizeOf(Pointer) = 4 then
    J.Shift(jsShr, jw32, jrT0, 1);
  J.Move(jw64, JT1, JMem(jrSelf, Integer(NativeInt(@FBodies) - NativeInt(Self))));
  J.Alu(jaAdd, jw64, JT1, JT0);
  J.Move(jw64, JT0, JMem(jrT1, 0));
  J.Branch(jcEq, jw64, JT0, JImm(0), Done);
  J.JumpIndirect(JT0);
  J.Jump(Done);
  J.Bind(Stale);
  J.Move(jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Invalid))), JImm(1));
  J.Bind(Done);
  J.Leave(JImm(0));
  if FastOut then
  begin
    J.Bind(FastChain);
    if (Loop <> nil) and (Block.PC = Loop.TailPC) then
    begin
      J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count))));
      J.Branch(jcGe, jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).LoopCut))), Done);
    end;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    EmitFastSuccessor(Block, Pending, Loop <> nil, Chain, Done);
{$ELSE}
    J.Call(@TPS2VUCore.FastSuccessor, [JSelf, JCtx]);
    J.BranchTest(jcEq, jw64, JT0, JT0, Chain);
    J.Move(jw64, JS1, JMem(jrSelf, Integer(NativeInt(@S.Cycles) - NativeInt(Self))));
    J.JumpIndirect(JT0);
{$ENDIF}
  end;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  // Keep the original cache pressure, block addresses and chaining
  // budget. The auxiliary entry is only used from the dispatcher.
  if (FIndex = 0) and (Block.PairCount = 2) and ((Block.Words[0] and $FFF0F800) = $50000000)
    and HasPlan and J.HasVectors and PS2VectorAVX512 and J.BeginAuxiliary(256 * 1024) then
  try
    var Alternate := PollCode(Block, Ordinary, Done);
    if Alternate <> nil then
      Result := Alternate;
  finally
    J.EndAuxiliary;
  end;
{$ENDIF}
  var Shape: TDiamondPlan;
  if HasPlan
    and VURegionEnabled
    and (FIndex = 1)
    and FVectorMemorySafe
    and DiamondShape(Block, Shape)
    and J.BeginAuxiliary(PS2VUBlockPairs * 32768) then
  try
    var Extra := J.Here;
    if EmitDiamond(Block, Plan, Shape, Ordinary, Chain) then
      Body := Extra;
  finally
    J.EndAuxiliary;
  end;
  J.ForgetLabels;
  J.Flush;
  FPairs[EntryPC shr 3].Entry := True;
  Block.Hash := Hash;
  Block.Native := Result;
  Block.Body := Body;
  if Body = OrdinaryBody then
    Block.FastEntry := FastEntry
  else
    Block.FastEntry := nil;
  if not FBlockMap.TryGetValue(Hash, Block.Next) then
    Block.Next := -1;
  if FBlockCount >= Length(FBlocks) then
    SetLength(FBlocks, Length(FBlocks) + 256);
  FBlocks[FBlockCount] := Block;
  PublishBody(Block, FBlockCount);
  FBlockMap.AddOrSetValue(Hash, FBlockCount);
  Inc(FBlockCount);
end;

procedure TPS2VUCore.ProfileMark(const Name: string);
begin
  if Assigned(JitProfile) then
    JitProfile(FJit.Here, Name);
end;

function TPS2VUCore.PlanFast(const Block: TPS2VUCompiledBlock; out Plan: TPS2VUFastPlan; Pairs: PPS2VUPair): Boolean;
var
  Cycle: Integer;

  procedure Need(Reg: Integer; Mask: Cardinal);
  begin
    if Reg <= 0 then
      Exit;
    for var K := 0 to 3 do
      if ((Mask and FieldBit(K)) <> 0) and (Plan.WriteAt[Reg, K] >= 0) then
        Cycle := Max(Cycle, Plan.WriteAt[Reg, K] + 4);
  end;

  procedure ReadExternal(Reg: Integer; Mask: Cardinal);
  begin
    if Reg <= 0 then
      Exit;
    for var K := 0 to 3 do
      if ((Mask and FieldBit(K)) <> 0) and (Plan.WriteAt[Reg, K] < 0) then
        if Plan.ReadAt[Reg, K] < 0 then
          Plan.ReadAt[Reg, K] := Cycle;
  end;

  procedure Write(const R: TPS2VURegUse);
  begin
    if (R.Dest <= 0) or (R.DestMask = 0) then
      Exit;
    for var K := 0 to 3 do
      if (R.DestMask and FieldBit(K)) <> 0 then
        Plan.WriteAt[R.Dest, K] := Cycle;
    Plan.WriteAny[R.Dest] := Cycle;
  end;

begin
  Result := False;
  // (Two pairs at least: a branch and its delay slot, or the E bit's.)
  if Block.PairCount < 2 then
    Exit;
  // The hardware has separate code and data RAM. Preserve per-pair code
  // guards for synthetic callers that deliberately alias the two buffers.
  if (NativeUInt(FData) < NativeUInt(FCode) + FCodeMask + 1)
    and (NativeUInt(FCode) < NativeUInt(FData) + FDataMask + 1) then
    Exit;
  FillChar(Plan, SizeOf(Plan), $FF);
  Cycle := 0;
  var DividerReady := -1;
  var PC := Block.PC;
  for var I := 0 to Block.PairCount - 1 do
  begin
    if not FastPair(Block.Words[I * 2], Block.Words[I * 2 + 1])
      and not ((I = Block.PairCount - 1) and QPair(Block.Words[I * 2], Block.Words[I * 2 + 1])) then
      Exit;
    var P: PPS2VUPair := @FPairs[PC shr 3];
    if Pairs <> nil then
      P := Pairs + I;
    Need(P.U.S1, P.U.M1);
    Need(P.U.S2, P.U.M2);
    Need(P.L.S1, P.L.M1);
    Need(P.L.S2, P.L.M2);
    var Latency := DividerLatency(P.Lower, P.Upper);
    if Latency <> 0 then
    begin
      if DividerReady < 0 then
        Plan.FirstDivide := Cycle
      else
        Cycle := Max(Cycle, DividerReady);
      DividerReady := Cycle + Latency;
    end
    else if ((P.Upper and $80000000) = 0) and ((P.Lower and $FE0007FF) = $800003BF) then
      DividerReady := 0; // WAITQ already lands the pending result.
    ReadExternal(P.U.S1, P.U.M1);
    ReadExternal(P.U.S2, P.U.M2);
    ReadExternal(P.L.S1, P.L.M1);
    ReadExternal(P.L.S2, P.L.M2);
    Plan.Issue[I] := Cycle;
    Write(P.U);
    Write(P.L);
    Inc(Cycle);
    PC := (PC + 8) and FCodeMask;
  end;
  Result := True;
end;

// Reproduce the reference queues at an observable block boundary. No flag
// instruction or callback runs while events are deferred. Keep even unused
// tail slots identical, so snapshots and later interpreter execution agree.
procedure TPS2VUCore.FinishFastFlags(Count: Integer; LastIssue, ClipLast: Int64);

  procedure Drain(Cycle: Int64);
  begin
    while (S.FlagQCount > 0) and (S.FlagQReady[0] <= Cycle) do
    begin
      S.MACBase := S.FlagQMAC[0];
      S.StatusBase := S.FlagQStatus[0];
      for var K := 1 to S.FlagQCount - 1 do
      begin
        S.FlagQMAC[K - 1] := S.FlagQMAC[K];
        S.FlagQStatus[K - 1] := S.FlagQStatus[K];
        S.FlagQReady[K - 1] := S.FlagQReady[K];
      end;
      Dec(S.FlagQCount);
    end;
  end;

begin
  for var I := 0 to Count - 1 do
  begin
    Drain(FJitEvents[I].Ready - 4);
    if S.FlagQCount < 4 then
    begin
      S.FlagQMAC[S.FlagQCount] := FJitEvents[I].MAC;
      S.FlagQStatus[S.FlagQCount] := FJitEvents[I].Status;
      S.FlagQReady[S.FlagQCount] := FJitEvents[I].Ready;
      Inc(S.FlagQCount);
    end;
  end;
  Drain(LastIssue);
  // The run's CLIP results, as each pair drained the clip queue to its issue
  // and then queued its own; then the queue as the last pair left it.
  for var I := 0 to FJitClipCount - 1 do
  begin
    DrainClip(FJitClipEvents[I].Ready - 4);
    if S.ClipQCount < 4 then
    begin
      S.ClipQValue[S.ClipQCount] := FJitClipEvents[I].Value;
      S.ClipQReady[S.ClipQCount] := FJitClipEvents[I].Ready;
      Inc(S.ClipQCount);
    end;
  end;
  FJitClipCount := 0;
  DrainClip(ClipLast);
  FClipVisible := S.ClipBase;
end;

procedure TPS2VUCore.DrainClip(Cycle: Int64);
begin
  while (S.ClipQCount > 0) and (S.ClipQReady[0] <= Cycle) do
  begin
    S.ClipBase := S.ClipQValue[0];
    for var K := 1 to S.ClipQCount - 1 do
    begin
      S.ClipQValue[K - 1] := S.ClipQValue[K];
      S.ClipQReady[K - 1] := S.ClipQReady[K];
    end;
    Dec(S.ClipQCount);
  end;
  FClipVisible := S.ClipBase;
end;

type
  // The flag (or clip) queue through a scheduled run, worked out when it is
  // compiled for an incoming queue of Count0 entries landing Off[K] cycles
  // into the run. What each slot and the base hold: -1 the base as it was
  // (not a slot), K < 4 incoming slot K's entry, EventSym + E the run's event E
  // (landing EvReady[E] cycles in). The run checks the incoming queue is so.
  TPS2VUQueueSim = record
    Valid: Boolean;
    Count0, Count, Base: Integer;
    Off, Slots: array[0..3] of Integer;
    // The base each pair's flag reads see (after its pipeline step).
    Visible: array[0..PS2VUBlockPairs - 1] of Integer;
    EvReady: array[0..PS2VUBlockPairs - 1] of Integer;
  end;

const
  // Queue symbols (TPS2VUQueueSim) of a run's event E, and of FCSET's value.
  EventSym = 64;
  ClipSetSym = EventSym + PS2VUBlockPairs;

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
// Leaf calls preserve the forwarded value in XMM0. Use the Win64 home
// space for the temporary MXCSR and restore the caller's full control
// word (including sticky flags) before any callbacks or block exits.
procedure StartRZ(P: PCardinal);
asm
        .       NOFRAME
        stmxcsr [rcx]
        mov     eax, [rcx]
        OR      eax, $7F80
        mov     [rsp + 8], eax
        ldmxcsr [rsp + 8]
end;

procedure EndRZ(P: PCardinal);
asm
        .       NOFRAME
        ldmxcsr [rcx]
end;
{$ENDIF}

// The scheduled path has no observation inside this span. Stage the LQ
// results before checking the exact range of every numerical input; any
// refusal leaves the original register file and ACC unchanged.
function TPS2VUCore.RunLoadedMaddRegion(Plan: PPS2VULoadedMaddRegion): NativeUInt;
var
  Scratch: TPS2VFArray;
  Acc: TPS2Reg128;
begin
  Result := $FFFFFFFF;
  if FMath[vrmMul] <> PS2RegisterMathNativeFor(vrmMul, rmNearest) then
    Exit;
  Move(FVF^, Scratch, SizeOf(Scratch));
  for var I := 0 to Plan.LoadCount - 1 do
  begin
    var L := Plan.Loads[I];
    Scratch[L.Reg] := DataAddress(Cardinal(Integer(FVI[L.Base]) + L.Offset))^;
  end;
  if PS2SelectMaddRange(@Scratch[0], Plan.Inputs, FAccMath[False]) <> PS2MaddRangeNative then
    Exit;
  Acc := S.ACC;
  Result := PS2MaddParallelRegionRun(@Scratch[0], @Acc, @Plan.Parallel);
  if Result = $FFFFFFFF then
    Exit;
  for var I := 0 to Plan.CommitCount - 1 do
  begin
    var Reg := Plan.Commits[I].Reg;
    FVF[Reg] := Scratch[Reg];
  end;
  S.ACC := Acc;
end;

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
// The usual finite DIV operands have an exact binary64 representation.
// Keep both original rounding steps. Special inputs and unmasked host
// exceptions retain the original scalar path.
function VUParallelQuotient(Numerator: Cardinal; Divisors, Quotients: PCardinal): Boolean;
asm
        .       NOFRAME
        stmxcsr [rsp + 8]
        mov     eax, [rsp + 8]
        and     eax, $1F80
        cmp     eax, $1F80
        jne     @@No
        mov     eax, ecx
        and     eax, $7F800000
        jz      @@No
        cmp     eax, $7F800000
        je      @@No
        vmovdqu xmm0, [rdx]
        mov     eax, $7F800000
        vpbroadcastd xmm1, eax
        vpand   xmm2, xmm0, xmm1
        vpxor   xmm3, xmm3, xmm3
        vpcmpeqd xmm3, xmm2, xmm3
        vpcmpeqd xmm2, xmm2, xmm1
        vpor    xmm2, xmm2, xmm3
        vptest  xmm2, xmm2
        jnz     @@No
        vpbroadcastd xmm1, ecx
        vcvtps2pd ymm1, xmm1
        vcvtps2pd ymm0, xmm0
        vdivpd  ymm1, ymm1, ymm0
        vcvtpd2ps xmm1, ymm1
        vmovdqu [r8], xmm1
        mov     eax, 1
        vzeroupper
        ret
@@No:
        xor     eax, eax
        vzeroupper
end;
{$ENDIF}

procedure TPS2VUCore.PrepareMatrixStage(Run: PPS2VURun; Plan: PPS2VUMatrixStage);
begin
  Run.StagedMaddValid := False;
  FBlockMap.StagedQuotientValid := False;
  if Plan.Vertex <> nil then
    Run.StagedVertex := nil;
  // Vector pairs touch no local memory. A post-only packet cannot
  // observe an intermediate result before the next KickProgress.
  if FKickPending and not (FPostOnly and Plan.Matrix.VectorPair) then
    Exit;
  if FMath[vrmMul] <> PS2RegisterMathNativeFor(vrmMul, rmNearest) then
    Exit;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  // The original register path can raise precision even when all guest
  // fields are in range. The packed products use embedded rounding.
  if Plan.Matrix.VectorPair and ((ReadHostMXCSR and $7FA0) <> $1FA0) then
    Exit;
{$ENDIF}
  if PS2MaddParallelStageRun(@FVF[0], Plan.Matrix, FBlockMap.StagedMadd, Plan.Inputs, FAccMath[False]) = $FFFFFFFF then
    Exit;
  Run.StagedMaddValid := True;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  if Plan.Numerator = nil then
    Exit;
  // Read only after the matrix has produced all of its original results.
  var Divisors: array[0..3] of Cardinal;
  Divisors[0] := Plan.Divisors[0]^;
  Divisors[1] := Plan.Divisors[1]^;
  Divisors[2] := Plan.Divisors[2]^;
  Divisors[3] := Plan.Divisors[3]^;
  if not VUParallelQuotient(Plan.Numerator^, @Divisors[0], @FBlockMap.StagedQuotients[0]) then
    Exit;
  FBlockMap.StagedQuotientValid := True;
  if Plan.Vertex <> nil then
    PrepareVertexStage(Run, Plan.Vertex);
{$ENDIF}
end;

// T6 already points into the same cache object throughout the verified
// call-free prefix. Outside it load the address at the point of use.
function TPS2VUCore.StageAddress(Value: Pointer): TJitOp;
begin
  if FBlockMap.EmitTransfer.VertexBase then
    Exit(JMem(jrT6, Integer(NativeInt(Value) - NativeInt(@FBlockMap.StagedVertex[0]))));
  FJit.Move(jw64, JT1, JImm(Int64(NativeUInt(Value))));
  Result := JMem(jrT1, 0);
end;

procedure TPS2VUCore.PrepareMaddRangeInputs(Run: PPS2VURun; Inputs: Cardinal);
begin
  var Missing := Inputs and not Run.CarryKnown;
  Run.CarryValid := (Run.CarryValid and not Missing) or PS2MaddRangeValidMask(@FVF[0], Missing, FAccMath[False]);
  Run.CarryKnown := Run.CarryKnown or Missing;
end;

destructor TPS2VUIndependentLoopPlan.Destroy;
begin
  Memo.Free;
  inherited;
end;

function TPS2VUCore.FindIndependentLoop(const Block: TPS2VUCompiledBlock): TPS2VUIndependentLoopPlan;

  function MatchesBody(Plan: TPS2VUIndependentLoopPlan): Boolean;
  begin
    Result := False;
    if (Plan = nil) or (Block.PC < Plan.HeadPC) or (Block.PC > Plan.TailPC) then
      Exit;
    if ((Block.PC - Plan.HeadPC) mod (PS2VUPlanPairs * 8)) <> 0 then
      Exit;
    var First := Integer((Block.PC - Plan.HeadPC) div 8);
    Result := (Block.PairCount = Min(PS2VUPlanPairs, Plan.PairCount - First))
      and CompareMem(@Block.Words[0], @Plan.Words[First * 2], Block.PairCount * 8);
  end;

begin
  Result := nil;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if FLoopMemoModel or (FIndex <> 1) or not FVectorMemorySafe or not PS2VectorAVX512 then
    Exit;
  if (Block.PairCount < 4) or (Block.PairCount > PS2VUPlanPairs) then
    Exit;
  var HeadPC := Block.PC;
  var Branch := Block.Words[(Block.PairCount - 2) * 2];
  var Upper := Block.Words[(Block.PairCount - 2) * 2 + 1];
  var Tail := (Branch shr 25 = $2D) and (Upper = $2FF);
  if Tail then
  begin
    var Imm := Integer(Branch and $7FF);
    if Imm >= $400 then
      Dec(Imm, $800);
    HeadPC := Cardinal(Integer(Block.PC) + (Block.PairCount - 1) * 8 + Imm * 8) and FCodeMask;
    if HeadPC >= Block.PC then
      Exit;
    var Offset := Block.PC - HeadPC;
    if ((Offset mod (PS2VUPlanPairs * 8)) <> 0) or (Offset > (PS2VULoopBodies - 1) * PS2VUPlanPairs * 8) then
      Exit;
  end
  else if Block.PairCount <> PS2VUPlanPairs then
    Exit;

  for var Plan in FBlockMap.LoopPlans do
    if (not Tail or (Plan.HeadPC = HeadPC)) and MatchesBody(Plan)
      and CompareMem(FCode + Plan.HeadPC, @Plan.Words[0], Plan.PairCount * 8) then
      Exit(Plan);

  if Tail then
  begin
    Result := PlanIndependentLoop(HeadPC);
    if not MatchesBody(Result) then
      FreeAndNil(Result);
  end
  else
    // A middle native body may be compiled before its head or tail.
    // Only the complete backward-branch proof can attach it to a plan.
    for var Back := 0 to PS2VULoopBodies - 1 do
    begin
      var Offset := Cardinal(Back * PS2VUPlanPairs * 8);
      if Block.PC < Offset then
        Break;
      Result := PlanIndependentLoop(Block.PC - Offset);
      if MatchesBody(Result) then
        Break;
      FreeAndNil(Result);
    end;
  if Result <> nil then
    FBlockMap.LoopPlans := FBlockMap.LoopPlans + [Result];
{$ENDIF}
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
// Prove affine memory accesses and the live-in values of a loop. Carried
// VF values are restored on a hit; the original final native turn remains
// responsible for the complete architectural and private pipeline state.
function TPS2VUCore.PlanIndependentLoop(HeadPC: Cardinal): TPS2VUIndependentLoopPlan;
var
  Decoded: array[0..PS2VUPlanPairs * PS2VULoopBodies - 1] of TPS2VUPair;
  Written, LiveIn: array[0..31] of Cardinal;
  RawLive: array[0..31] of Boolean;
  BodyBlock: TPS2VUCompiledBlock;
  BodyPlan, TailPlan: TPS2VUFastPlan;
  AccWritten: Cardinal;
  IWritten: Boolean;
  CounterAt: Integer;
  ReadRegs, ReadOffsets, ReadPairs: array[0..15] of Integer;
  WritePairs: array[0..19] of Integer;
  Plan: TPS2VUIndependentLoopPlan;

  function SignedOffset(Value: Cardinal; Bits: Integer): Integer;
  begin
    Result := Integer(Value and ((Cardinal(1) shl Bits) - 1));
    if (Result and (1 shl (Bits - 1))) <> 0 then
      Dec(Result, 1 shl Bits);
  end;

  procedure ReadVF(Reg: Integer; Mask: Cardinal);
  begin
    if Reg > 0 then
    begin
      LiveIn[Reg] := LiveIn[Reg] or (Mask and not Written[Reg]);
      // Native arithmetic may inspect inactive source fields before
      // applying the guest write mask, including host precision effects.
      RawLive[Reg] := RawLive[Reg] or (Written[Reg] <> 15);
    end;
  end;

  procedure WriteVF(Reg: Integer; Mask: Cardinal);
  begin
    if Reg > 0 then
      Written[Reg] := Written[Reg] or Mask;
  end;

  function AddRead(Reg, Offset, PairIndex: Integer): Boolean;
  begin
    Result := False;
    if Plan.ReadQuads = Length(ReadRegs) then
      Exit;
    for var I := 0 to Plan.ReadQuads - 1 do
      if (ReadRegs[I] = Reg) and (ReadOffsets[I] = Offset) then
        Exit;
    ReadRegs[Plan.ReadQuads] := Reg;
    ReadOffsets[Plan.ReadQuads] := Offset;
    ReadPairs[Plan.ReadQuads] := PairIndex;
    for var I := 0 to Plan.ReadCount - 1 do
      if Plan.Reads[I].Reg = Reg then
      begin
        // Partial loads need the same complete raw span as full loads.
        // Different fields may be loaded in a different address order;
        // the memory-order proof still uses each original read position.
        var Last := Max(Offset, Plan.Reads[I].First + Plan.Reads[I].Count - 1);
        Plan.Reads[I].First := Min(Offset, Plan.Reads[I].First);
        Plan.Reads[I].Count := Last - Plan.Reads[I].First + 1;
        Inc(Plan.ReadQuads);
        Exit(True);
      end;
    if Plan.ReadCount = Length(Plan.Reads) then
      Exit;
    var Span: PPS2VULoopReadSpan := @Plan.Reads[Plan.ReadCount];
    Span.Reg := Reg;
    Span.First := Offset;
    Span.Count := 1;
    Inc(Plan.ReadCount);
    Inc(Plan.ReadQuads);
    Result := True;
  end;

  function AddWrite(Reg, Offset, PairIndex: Integer): Boolean;
  begin
    Result := False;
    if Plan.WriteCount = Length(Plan.WriteOffsets) then
      Exit;
    var Span := -1;
    for var I := 0 to Plan.WriteSpanCount - 1 do
      if Plan.Writes[I].Reg = Reg then
      begin
        Span := I;
        Break;
      end;
    if Span < 0 then
    begin
      if Plan.WriteSpanCount = Length(Plan.Writes) then
        Exit;
      Span := Plan.WriteSpanCount;
      Plan.Writes[Span].Reg := Reg;
      Plan.Writes[Span].First := Offset;
      Plan.Writes[Span].Last := Offset;
      Inc(Plan.WriteSpanCount);
    end;
    for var I := 0 to Plan.WriteCount - 1 do
      if (Plan.WriteSpans[I] = Span) and (Plan.WriteOffsets[I] = Offset) then
        Exit;
    Plan.WriteSpans[Plan.WriteCount] := Span;
    Plan.WriteOffsets[Plan.WriteCount] := Offset;
    WritePairs[Plan.WriteCount] := PairIndex;
    Plan.Writes[Span].First := Min(Plan.Writes[Span].First, Offset);
    Plan.Writes[Span].Last := Max(Plan.Writes[Span].Last, Offset);
    Inc(Plan.WriteCount);
    Result := True;
  end;

  // Same-base writes may replace already consumed inputs, but must never
  // change any later read. The live guard excludes physical wrapping and
  // cross-base aliases. Check six remaining turns or seven whole turns.
  function CheckMemoryOrder(Turns: Integer): Boolean;
  begin
    Result := False;
    for var W := 0 to Plan.WriteCount - 1 do
    begin
      var Reg := Plan.Writes[Plan.WriteSpans[W]].Reg;
      for var R := 0 to Plan.ReadQuads - 1 do
      begin
        if ReadRegs[R] <> Reg then
          Continue;
        for var T := 0 to Turns - 1 do
          for var U := T to Turns - 1 do
            if ((T < U) or (WritePairs[W] < ReadPairs[R]))
              and (Plan.WriteOffsets[W] + T * Plan.VIDelta[Reg] = ReadOffsets[R] + U * Plan.VIDelta[Reg]) then
              Exit;
      end;
    end;
    Result := True;
  end;

  function CheckUpper(Upper: Cardinal): Boolean;
  begin
    Result := False;
    if (Upper and $7E000000) <> 0 then
      Exit;
    if (Upper and $80000000) <> 0 then
    begin
      if (Upper and $7FFFFFFF) <> $2FF then
        Exit;
      IWritten := True;
      Exit(True);
    end;
    var Fn := Upper and $3F;
    var Mask := (Upper shr 21) and 15;
    if Fn >= $3C then
    begin
      Fn := ((Upper shr 4) and $7C) or (Upper and 3);
      case Fn of
        $2F, $10..$17, $1D:
          Exit(True);
        $00..$07, $18..$1B, $28, $2A, $2C:
          AccWritten := AccWritten or Mask;
        $1E, $22, $26:
          begin
            if not IWritten then
              Exit;
            AccWritten := AccWritten or Mask;
          end;
        $08..$0F, $29, $2D:
          if (Mask and not AccWritten) <> 0 then
            Exit;
        $23, $27:
          if not IWritten or ((Mask and not AccWritten) <> 0) then
            Exit;
      else
        Exit;
      end;
    end
    else
      case Fn of
        $08..$0F, $29, $2D:
          if (Mask and not AccWritten) <> 0 then
            Exit;
        $23, $27:
          if not IWritten or ((Mask and not AccWritten) <> 0) then
            Exit;
        $00..$07, $10..$1B, $28, $2A..$2C, $2F:
          Exit(True);
        $1D..$1F, $22, $26:
          if not IWritten then
            Exit;
      else
        Exit;
      end;
    Result := True;
  end;

  function CheckLower(Index: Integer; Lower, Upper: Cardinal): Boolean;
  begin
    Result := False;
    if (Upper and $80000000) <> 0 then
      Exit(True);
    if Index = Plan.PairCount - 2 then
      Exit(True); // The only branch is already checked.
    var Fs := Integer((Lower shr 11) and 15);
    var Ft := Integer((Lower shr 16) and 15);
    var Mask := (Lower shr 21) and 15;
    if (Lower shr 25 = $40) and ((Lower and 63) = $32) then
    begin
      var Offset := SignedOffset(Lower shr 6, 5);
      if (Fs <> Ft) or (Ft = 0) then
        Exit;
      if Ft <> Plan.CounterReg then
      begin
        if Offset <= 0 then
          Exit;
        Inc(Plan.VIDelta[Ft], Offset);
        Exit(True);
      end;
      if (CounterAt >= 0) or (Index = Plan.PairCount - 3) then
        Exit;
      var Step := -Offset;
      if Step <= 0 then
        Exit;
      CounterAt := Index;
      Plan.CounterStep := Step;
      Plan.CounterBeforeBranch := Index < Plan.PairCount - 2;
      Plan.VIDelta[Plan.CounterReg] := -Step;
      Exit(True);
    end;
    if Lower = $8000033C then
      Exit(True);
    case Lower shr 25 of
      $00:
        begin
          if (Mask = 0) or (((Lower shr 16) and 31) = 0) or (Fs = Plan.CounterReg) then
            Exit;
          Result := AddRead(Fs, Plan.VIDelta[Fs] + SignedOffset(Lower, 11), Index);
        end;
      $01:
        begin
          if (Mask <> 15) or (Ft = 0) or (Ft = Plan.CounterReg) then
            Exit;
          Result := AddWrite(Ft, Plan.VIDelta[Ft] + SignedOffset(Lower, 11), Index);
        end;
      $08:
        begin
          if (Fs <> Ft) or (Ft = 0) or (Ft = Plan.CounterReg) then
            Exit;
          var Imm := Integer((Lower and $7FF) or ((Lower shr 10) and $7800));
          if (Imm <= 0) or (Imm > 64) then
            Exit;
          Inc(Plan.VIDelta[Ft], Imm);
          Result := True;
        end;
      $40:
        begin
          if (Lower and 63) < $3C then
            Exit;
          case ((Lower shr 4) and $7C) or (Lower and 3) of
            $30, $31:
              Result := True; // MOVE/MR32; decoded paired VF use is below.
            $34:
              begin
                if (Mask <> 15) or (((Lower shr 16) and 31) = 0) or (Fs = 0) or (Fs = Plan.CounterReg) then
                  Exit;
                if not AddRead(Fs, Plan.VIDelta[Fs], Index) then
                  Exit;
                Inc(Plan.VIDelta[Fs]);
                Result := True;
              end;
            $35:
              begin
                if (Mask <> 15) or (Ft = 0) or (Ft = Plan.CounterReg) then
                  Exit;
                if not AddWrite(Ft, Plan.VIDelta[Ft], Index) then
                  Exit;
                Inc(Plan.VIDelta[Ft]);
                Result := True;
              end;
          end;
        end;
    end;
  end;

  function FullFlagOverwrite(First, Count: Integer; const Schedule: TPS2VUFastPlan): Boolean;
  var
    Recent: array[0..3] of Integer;
  begin
    var FlagCount := 0;
    var FullQueue := False;
    for var I := 0 to Count - 1 do
      if Decoded[First + I].SetsFlags then
      begin
        var Issue := Schedule.Issue[I];
        Recent[FlagCount and 3] := Issue;
        Inc(FlagCount);
        if FlagCount >= 4 then
        begin
          var Oldest := Recent[FlagCount and 3];
          FullQueue := FullQueue or ((Oldest >= 4) and (Issue - Oldest <= 3));
        end;
      end;
    Result := FullQueue and (FlagCount >= 12);
  end;

begin
  Result := nil;
  if (FIndex <> 1) or not FVectorMemorySafe or (FDataMask <> $3FFF) or ((HeadPC and 7) <> 0)
    or (FCodeMask < 15) or (HeadPC > FCodeMask - 7) then
    Exit;
  Plan := TPS2VUIndependentLoopPlan.Create;
  try
    Plan.HeadPC := HeadPC;
    for var I := 0 to High(Decoded) - 1 do
    begin
      var PC := HeadPC + Cardinal(I) * 8;
      if PC > FCodeMask - 7 then
        Exit;
      var Lower := PCardinal(FCode + PC)^;
      var Upper := PCardinal(FCode + PC + 4)^;
      if not FastPair(Lower, Upper) or ((Upper and $40000000) <> 0) then
        Exit;
      Plan.Words[I * 2] := Lower;
      Plan.Words[I * 2 + 1] := Upper;
      if ((Upper and $80000000) = 0) and ((Lower shr 25) in [$20, $21, $24, $25, $28, $29, $2C..$2F]) then
      begin
        if (I < PS2VUPlanPairs + 2) or (PC > FCodeMask - 15) or (Lower shr 25 <> $2D) or (Upper <> $2FF)
          or ((Cardinal(Integer(PC) + 8 + SignedOffset(Lower, 11) * 8) and FCodeMask) <> HeadPC) then
          Exit;
        Plan.CounterReg := (Lower shr 11) and 15;
        if Plan.CounterReg = 0 then
          Exit;
        Plan.Words[(I + 1) * 2] := PCardinal(FCode + PC + 8)^;
        Plan.Words[(I + 1) * 2 + 1] := PCardinal(FCode + PC + 12)^;
        if Plan.Words[(I + 1) * 2 + 1] <> $2FF then
          Exit;
        Plan.PairCount := I + 2;
        Break;
      end;
    end;
    if Plan.PairCount = 0 then
      Exit;
    Plan.BodyCount := (Plan.PairCount + PS2VUPlanPairs - 1) div PS2VUPlanPairs;
    Plan.TailPC := HeadPC + Cardinal(Plan.BodyCount - 1) * PS2VUPlanPairs * 8;
    FillChar(Written, SizeOf(Written), 0);
    FillChar(LiveIn, SizeOf(LiveIn), 0);
    FillChar(RawLive, SizeOf(RawLive), 0);
    AccWritten := 0;
    IWritten := False;
    CounterAt := -1;
    for var I := 0 to Plan.PairCount - 1 do
    begin
      var Lower := Plan.Words[I * 2];
      var Upper := Plan.Words[I * 2 + 1];
      if not CheckUpper(Upper) or not CheckLower(I, Lower, Upper) then
        Exit;
      DecodePair(Decoded[I], Lower, Upper);
      var P: PPS2VUPair := @Decoded[I];
      ReadVF(P.U.S1, P.U.M1);
      ReadVF(P.U.S2, P.U.M2);
      ReadVF(P.L.S1, P.L.M1);
      ReadVF(P.L.S2, P.L.M2);
      WriteVF(P.U.Dest, P.U.DestMask);
      WriteVF(P.L.Dest, P.L.DestMask);
    end;
    if (AccWritten <> 15) or (Plan.ReadCount = 0) or (Plan.WriteCount = 0) or (CounterAt < 0) then
      Exit;
    for var I := 0 to Plan.ReadCount - 1 do
      if Plan.VIDelta[Plan.Reads[I].Reg] <> Plan.Reads[I].Count then
        Exit;
    for var I := 0 to Plan.WriteSpanCount - 1 do
      if Plan.VIDelta[Plan.Writes[I].Reg] <= Plan.Writes[I].Last - Plan.Writes[I].First then
        Exit;
    if not CheckMemoryOrder(6) then
      Exit;
    Plan.WholeMemorySafe := CheckMemoryOrder(7);
    for var K := 0 to Plan.WriteCount - 1 do
    begin
      var W := Plan.WriteSpans[K];
      var Offset := (Plan.WriteOffsets[K] - Plan.Writes[W].First) * 16;
      var Last := Plan.WriteRunCount - 1;
      if (Last >= 0) and (Plan.WriteRuns[Last].Span = W) and
        (Plan.WriteRuns[Last].ByteOffset + Plan.WriteRuns[Last].Bytes = Offset) then
        Inc(Plan.WriteRuns[Last].Bytes, 16)
      else
      begin
        var N := Plan.WriteRunCount;
        Plan.WriteRuns[N].First := K;
        Plan.WriteRuns[N].Span := W;
        Plan.WriteRuns[N].ByteOffset := Offset;
        Plan.WriteRuns[N].Bytes := 16;
        Inc(Plan.WriteRunCount);
      end;
    end;
    if Plan.WriteRunCount = 1 then
    begin
      var R := Plan.WriteRuns[0];
      Plan.LinearStores := (R.ByteOffset = 0) and (R.Bytes = Plan.VIDelta[Plan.Writes[R.Span].Reg] * 16);
    end;
    // The raw key includes each complete affine input span, including
    // unused words between its real read sites. Bound the total payload.
    Plan.ReadQuads := 0;
    for var I := 0 to Plan.ReadCount - 1 do
      Inc(Plan.ReadQuads, Plan.Reads[I].Count);
    if Plan.ReadQuads > 16 then
      Exit;
    // Stable raw key order is by source VI register.
    for var I := 1 to Plan.ReadCount - 1 do
    begin
      var Span := Plan.Reads[I];
      var K := I;
      while (K > 0) and (Plan.Reads[K - 1].Reg > Span.Reg) do
      begin
        Plan.Reads[K] := Plan.Reads[K - 1];
        Dec(K);
      end;
      Plan.Reads[K] := Span;
    end;
    for var R := 1 to 15 do
      if Plan.VIDelta[R] <> 0 then
      begin
        Plan.VIChanges[Plan.VIChangeCount] := R;
        Inc(Plan.VIChangeCount);
      end;
    Plan.LiveVFFirst[0] := 0;
    Plan.LiveVFLength[0] := 1;
    Plan.LiveVFSpanCount := 1;
    Plan.LiveVFCount := 1;
    for var R := 1 to 31 do
    begin
      // The middle key already compares the complete raw value of every
      // architectural live-in. Only additional raw inputs need a suffix.
      if RawLive[R] and (LiveIn[R] = 0) then
      begin
        Plan.FinalKeyRegs[Plan.FinalKeyRegCount] := R;
        Inc(Plan.FinalKeyRegCount);
      end;
      if Written[R] <> 0 then
      begin
        Plan.FinalWrittenRegs[Plan.FinalWrittenCount] := R;
        Plan.FinalWrittenMasks[Plan.FinalWrittenCount] := Written[R];
        Inc(Plan.FinalWrittenCount);
      end;
      if (LiveIn[R] and Written[R]) <> 0 then
      begin
        if Plan.CarriedCount = Length(Plan.Carried) then
          Exit;
        Plan.Carried[Plan.CarriedCount] := R;
        Inc(Plan.CarriedCount);
      end;
      if LiveIn[R] = 0 then
        Continue;
      if Plan.LiveVFCount = Length(Plan.LiveVFFirst) then
        Exit;
      var Last := Plan.LiveVFSpanCount - 1;
      if Plan.LiveVFFirst[Last] + Plan.LiveVFLength[Last] = R then
        Inc(Plan.LiveVFLength[Last])
      else
      begin
        Plan.LiveVFFirst[Plan.LiveVFSpanCount] := R;
        Plan.LiveVFLength[Plan.LiveVFSpanCount] := 1;
        Inc(Plan.LiveVFSpanCount);
      end;
      Inc(Plan.LiveVFCount);
    end;
    // Each original native body retains its own exact issue schedule.
    // The final full turn replaces all physical flag and VI history slots.
    var FullQueue := False;
    // Only the fields still pending at a scheduled body's exit are written
    // by StoreReady. Record those writes, preserving every older field.
    var ReadyAt: array[0..31,0..4] of Integer;
    FillChar(ReadyAt, SizeOf(ReadyAt), $FF);
    Plan.FinalLoadSource := -1;
    Plan.FinalBranchSource := -1;
    var TailFirst := (Plan.BodyCount - 1) * PS2VUPlanPairs;
    for var First := 0 to Plan.BodyCount - 1 do
    begin
      var Offset := First * PS2VUPlanPairs;
      BodyBlock := Default(TPS2VUCompiledBlock);
      BodyBlock.PC := HeadPC + Cardinal(Offset) * 8;
      BodyBlock.PairCount := Min(PS2VUPlanPairs, Plan.PairCount - Offset);
      Move(Plan.Words[Offset * 2], BodyBlock.Words[0], BodyBlock.PairCount * 8);
      if not PlanFast(BodyBlock, BodyPlan, @Decoded[Offset]) then
        Exit;
      FullQueue := FullQueue or FullFlagOverwrite(Offset, BodyBlock.PairCount, BodyPlan);
      var Pending := Max(BodyPlan.Issue[BodyBlock.PairCount - 1] - 3, -1);
      for var R := 1 to 31 do
        if BodyPlan.WriteAny[R] > Pending then
        begin
          for var K := 0 to 3 do
            if BodyPlan.WriteAt[R, K] > Pending then
              ReadyAt[R, K] := Plan.TurnCycles + BodyPlan.WriteAt[R, K] + 4;
          ReadyAt[R, 4] := Plan.TurnCycles + BodyPlan.WriteAny[R] + 4;
        end;
      for var I := Max(0, BodyBlock.PairCount - 3) to BodyBlock.PairCount - 1 do
      begin
        Plan.FinalBranchSource := Plan.FinalLoadSource;
        var Reg := Decoded[Offset + I].VIWrite;
        if Reg >= 0 then
          Plan.FinalLoadSource := Reg;
      end;
      Inc(Plan.TurnCycles, BodyPlan.Issue[BodyBlock.PairCount - 1] + 1);
      if Offset = TailFirst then
        TailPlan := BodyPlan;
    end;
    if not FullQueue then
      Exit;
    var TailCount := Plan.PairCount - TailFirst;
    var LastFlag := -1;
    for var I := 0 to TailCount - 1 do
      if Decoded[TailFirst + I].SetsFlags then
        LastFlag := TailPlan.Issue[I];
    if (TailPlan.Issue[TailCount - 1] < 3)
      or ((LastFlag >= 0) and (LastFlag + 4 > TailPlan.Issue[TailCount - 1])) then
      Exit;
    // The original final turn must replace both VI history
    // values. The last pair writes a VI and an earlier history pair writes
    // the preceding old value that the last pair retains.
    if Decoded[Plan.PairCount - 1].VIWrite <= 0 then
      Exit;
    var OldHistory := False;
    for var B := 1 to Plan.BodyCount - 1 do
      for var I := B * PS2VUPlanPairs - 3 to B * PS2VUPlanPairs - 1 do
        OldHistory := OldHistory or (Decoded[I].VIWrite > 0);
    for var I := Plan.PairCount - 3 to Plan.PairCount - 2 do
      OldHistory := OldHistory or (Decoded[I].VIWrite > 0);
    if not OldHistory then
      Exit;
    for var R := 1 to 31 do
      for var K := 0 to 4 do
        if ReadyAt[R, K] >= 0 then
        begin
          var N := Plan.FinalReadyCount;
          Plan.FinalReady[N].Reg := R;
          Plan.FinalReady[N].Field := K;
          Plan.FinalReady[N].Offset := ReadyAt[R, K];
          Inc(Plan.FinalReadyCount);
        end;
    PlanWideLoop(Plan);
    Result := Plan;
  finally
    if Result = nil then
      Plan.Free;
  end;
end;
{$ENDIF}

// Certify the actual source fields of each unchanged numerical version.
// A later masked write invalidates only the fields it replaces.
procedure CertifyNumericalTerms(var Terms: array of TPS2VUWideLoopTerm; Stride, GroupMask: Cardinal);
var
  Checked: array[0..37] of Cardinal;

  function RequiredFields(const Term: TPS2VUWideLoopTerm; Reg: Cardinal): Cardinal;
  begin
    Result := 0;
    if not ((Term.Operation and 7) in [0, 1]) then
      Exit;
    var Mask := Term.Mask and 15;
    if Term.SourceA div Stride = Reg then
      Result := Mask;
    if Term.SourceB div Stride = Reg then
    begin
      if (Term.Broadcast < 4) and (Mask <> 0) then
        Result := Result or (Cardinal(1) shl Term.Broadcast)
      else
        Result := Result or Mask;
    end;
  end;

  function FieldsBeforeWrite(Reg: Cardinal; First: Integer): Cardinal;
  begin
    Result := 0;
    var Remaining: Cardinal := 15;
    for var I := First to High(Terms) do
    begin
      var Term := Terms[I];
      Result := Result or (RequiredFields(Term, Reg) and Remaining);
      if Term.Destination div Stride = Reg then
        Remaining := Remaining and not (Term.Mask and 15);
      if Remaining = 0 then
        Break;
    end;
  end;

  function CheckFields(Reg: Cardinal; First: Integer): Cardinal;
  begin
    Result := 0;
    if (RequiredFields(Terms[First], Reg) and not Checked[Reg]) = 0 then
      Exit;
    var Fields := FieldsBeforeWrite(Reg, First) and not Checked[Reg];
    Checked[Reg] := Checked[Reg] or Fields;
    Result := Fields * GroupMask;
  end;

begin
  FillChar(Checked, SizeOf(Checked), 0);
  for var I := 0 to High(Terms) do
  begin
    var Term: PPS2VUWideLoopTerm := @Terms[I];
    if (Term.Operation and 7) in [0, 1] then
    begin
      Term.CheckA := CheckFields(Term.SourceA div Stride, I);
      Term.CheckB := CheckFields(Term.SourceB div Stride, I);
    end;
    var Dest := Term.Destination div Stride;
    if Dest < Cardinal(Length(Checked)) then
      Checked[Dest] := Checked[Dest] and not (Term.Mask and 15);
  end;
end;

// The affine memory-order proof allows all original read bytes to be
// gathered privately. Interleaved loads and stores still observe the
// numerical register versions at their original pair positions.
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
procedure TPS2VUCore.PlanWideLoop(Loop: TPS2VUIndependentLoopPlan);
var
  Delta: array[0..15] of Integer;
  LastLoad: array[0..31] of Integer;
  TermAt: array[0..PS2VUPlanPairs * PS2VULoopBodies - 1] of Integer;
  Terms: array[0..PS2VUPlanPairs * PS2VULoopBodies - 1] of TPS2VUWideLoopTerm;
  TermCount, MathCount, InputCount, OutputCount, ImmediateCount: Integer;

  // The tail drains all flag events. Retain the physical queue slots as
  // well as the last affine integer histories, including unused slots.
  procedure PlanFinal;
  var
    Block: TPS2VUCompiledBlock;
    Schedule: TPS2VUFastPlan;
    Decoded: array[0..PS2VUPlanPairs - 1] of TPS2VUPair;
    FlagTerms, FlagReady: array[0..3] of Integer;
    Relative: array[0..15] of Integer;
    FlagCount, LastTerm, BaseTerm, LoadReg, BranchReg: Integer;
    LoadSource, BranchSource, LoadBefore, BranchBefore: Integer;

    procedure Drain(Issue: Integer);
    begin
      while (FlagCount > 0) and (FlagReady[0] <= Issue) do
      begin
        BaseTerm := FlagTerms[0];
        for var K := 1 to FlagCount - 1 do
        begin
          FlagTerms[K - 1] := FlagTerms[K];
          FlagReady[K - 1] := FlagReady[K];
        end;
        Dec(FlagCount);
      end;
    end;

  begin
    if (Loop.FinalLoadSource <= 0) or (Loop.FinalBranchSource <= 0) then
      Exit;
    FillChar(Relative, SizeOf(Relative), 0);
    FillChar(FlagTerms, SizeOf(FlagTerms), $FF);
    FillChar(FlagReady, SizeOf(FlagReady), 0);
    FlagCount := 0;
    LastTerm := -1;
    BaseTerm := -1;
    LoadReg := -1;
    BranchReg := -1;
    LoadSource := -1;
    BranchSource := -1;
    LoadBefore := 0;
    BranchBefore := 0;
    var Start := 0;
    for var B := 0 to Loop.BodyCount - 1 do
    begin
      var First := B * PS2VUPlanPairs;
      Block := Default(TPS2VUCompiledBlock);
      Block.PC := Loop.HeadPC + Cardinal(First * 8);
      Block.PairCount := Min(PS2VUPlanPairs, Loop.PairCount - First);
      Move(Loop.Words[First * 2], Block.Words[0], Block.PairCount * 8);
      for var I := 0 to Block.PairCount - 1 do
        DecodePair(Decoded[I], Block.Words[I * 2], Block.Words[I * 2 + 1]);
      if not PlanFast(Block, Schedule, @Decoded[0]) then
        Exit;
      for var I := 0 to Block.PairCount - 1 do
      begin
        var Issue := Start + Schedule.Issue[I];
        Drain(Issue);
        var Reg := Decoded[I].VIWrite;
        if I >= Block.PairCount - 3 then
        begin
          if (I > 0) and (Schedule.Issue[I] > Schedule.Issue[I - 1] + 1) then
            LoadReg := -1;
          BranchReg := LoadReg;
          BranchSource := LoadSource;
          BranchBefore := LoadBefore;
          LoadReg := Reg;
          if Reg >= 0 then
          begin
            LoadSource := Reg;
            LoadBefore := Relative[Reg];
          end;
        end;
        if Reg > 0 then
        begin
          var Lower := Decoded[I].Lower;
          if (Decoded[I].Upper and $80000000) <> 0 then
            Exit;
          if Lower shr 25 = $08 then
            Inc(Relative[Reg], Integer((Lower and $7FF) or ((Lower shr 10) and $7800)))
          else if (Lower shr 25 = $40) and ((Lower and 63) = $32) then
          begin
            var Offset := Integer((Lower shr 6) and 31);
            if Offset >= 16 then
              Dec(Offset, 32);
            Inc(Relative[Reg], Offset);
          end
          else if ((Lower and $FE00003C) = $8000003C) and
            ((((Lower shr 4) and $7C) or (Lower and 3)) in [$34, $35]) then
            Inc(Relative[Reg])
          else
            Exit;
        end;
        if Decoded[I].SetsFlags then
        begin
          var Term := TermAt[First + I];
          if (Term < 0) or (FlagCount >= 4) or not ((Terms[Term].Operation and 7) in [0, 1, 7]) then
            Exit;
          LastTerm := Term;
          FlagTerms[FlagCount] := Term;
          FlagReady[FlagCount] := Issue + 4;
          Inc(FlagCount);
        end;
      end;
      Inc(Start, Schedule.Issue[Block.PairCount - 1] + 1);
    end;
    if (Start <> Loop.TurnCycles) or (FlagCount <> 0) or (BaseTerm <> LastTerm) or (LastTerm < 0)
      or (LoadSource <> Loop.FinalLoadSource) or (BranchSource <> Loop.FinalBranchSource)
      or not CompareMem(@Relative[0], @Loop.VIDelta[0], SizeOf(Relative)) then
      Exit;
    for var K := 0 to 3 do
    begin
      if FlagTerms[K] < 0 then
        Exit;
      var F: TPS2VUWideFinalFlag;
      F.Term := FlagTerms[K];
      F.Slot := K;
      F.Ready := FlagReady[K];
      // Sort by numerical event for one prefix reduction at run time.
      var At := K;
      while (At > 0) and (Loop.WideFinal.Flags[At - 1].Term > F.Term) do
      begin
        Loop.WideFinal.Flags[At] := Loop.WideFinal.Flags[At - 1];
        Dec(At);
      end;
      Loop.WideFinal.Flags[At] := F;
    end;
    Loop.WideFinal.LoadReg := LoadReg;
    Loop.WideFinal.BranchReg := BranchReg;
    Loop.WideFinal.LoadOffset := Word(LoadBefore - Relative[LoadSource]);
    Loop.WideFinal.BranchOffset := Word(BranchBefore - Relative[BranchSource]);
    Loop.WideFinal.Valid := True;
  end;


  // All native source loads read a full vector. A partially written slot
  // must retain its original inactive fields. ACC is private in the runner
  // and starts at zero, independent of the scratch register file.
  procedure PlanInitialSlots;
  var
    Defined, Written, Live, Zero: array[0..72] of Boolean;

    procedure Need(Slot: Integer);
    begin
      if not Defined[Slot] then
      begin
        Zero[Slot] := True;
        Defined[Slot] := True;
      end;
    end;

  begin
    Loop.WideInitialCount := 0;
    Loop.WideResetCount := 0;
    FillChar(Defined, SizeOf(Defined), 0);
    FillChar(Written, SizeOf(Written), 0);
    FillChar(Live, SizeOf(Live), 0);
    FillChar(Zero, SizeOf(Zero), 0);
    for var Span := 0 to Loop.LiveVFSpanCount - 1 do
      for var R := Loop.LiveVFFirst[Span] to Loop.LiveVFFirst[Span] + Loop.LiveVFLength[Span] - 1 do
      begin
        Defined[R] := True;
        Live[R] := True;
      end;
    for var I := 0 to InputCount - 1 do
    begin
      var R := Loop.WideInputs[I].Reg;
      Defined[R] := True;
      Live[R] := False; // the input supplies every turn, after the live copy
    end;
    for var I := 0 to ImmediateCount - 1 do
      Defined[33 + I] := True;
    for var I := 0 to TermCount - 1 do
    begin
      var T := Terms[I];
      Need(T.SourceA div 64);
      if not ((T.Operation and 7) in [4, 5, 6]) then
        Need(T.SourceB div 64);
      if (T.Destination <> $FFFFFFFF) and (T.Destination <> 32 * 64) then
      begin
        var R := T.Destination div 64;
        if T.Mask <> $FFFF then
          Need(R);
        Defined[R] := True;
        Written[R] := True;
      end;
    end;
    for var I := 0 to OutputCount - 1 do
      Need(Loop.WideOutputs[I]);
    for var I := 0 to Loop.CarriedCount - 1 do
      Need(Loop.Carried[I]);
    for var I := 0 to ImmediateCount - 1 do
      Assert(not Written[33 + I]);
    for var R := 0 to High(Defined) do
      if Live[R] or Zero[R] then
      begin
        var Slot := Byte(R or (Ord(Zero[R]) shl 7));
        if Written[R] then
        begin
          Loop.WideReset[Loop.WideResetCount] := Slot;
          Inc(Loop.WideResetCount);
        end
        else
        begin
          Loop.WideInitial[Loop.WideInitialCount] := Slot;
          Inc(Loop.WideInitialCount);
        end;
      end;
  end;

  function LaneMask(Mask: Cardinal): Cardinal;
  begin
    Result := (((Mask and 8) shr 3) or ((Mask and 4) shr 1) or ((Mask and 2) shl 1) or ((Mask and 1) shl 3)) * $1111;
  end;

  procedure AddCopy(Source, Dest: Integer; Mask: Cardinal);
  begin
    var Term: PPS2VUWideLoopTerm := @Terms[TermCount];
    Term^ := Default(TPS2VUWideLoopTerm);
    Term.SourceA := Source * 64;
    Term.Destination := Dest * 64;
    Term.Operation := 5;
    Term.Broadcast := 4;
    Term.Mask := LaneMask(Mask);
    Inc(TermCount);
  end;

  function ReadInput(Lower: Cardinal; Increment: Boolean): Boolean;
  begin
    Result := False;
    if InputCount = Length(Loop.WideInputs) then
      Exit;
    var Base := Integer((Lower shr 11) and 15);
    var Dest := Integer((Lower shr 16) and 31);
    var Mask := (Lower shr 21) and 15;
    if (Dest = 0) or (Mask = 0) then
      Exit;
    var Offset := Delta[Base];
    if Increment then
      Inc(Delta[Base])
    else
    begin
      var Imm := Integer(Lower and $7FF);
      if Imm >= $400 then
        Dec(Imm, $800);
      Inc(Offset, Imm);
    end;
    for var R := 0 to Loop.ReadCount - 1 do
      if Loop.Reads[R].Reg = Base then
      begin
        Offset := Offset - Loop.Reads[R].First;
        if (Offset < 0) or (Offset >= Loop.Reads[R].Count) then
          Exit;
        var Slot := Dest;
        if (TermCount <> 0) or (Mask <> 15) then
        begin
          Slot := 37 + InputCount;
          AddCopy(Slot, Dest, Mask);
        end;
        Loop.WideInputs[InputCount].Reg := Slot;
        Loop.WideInputs[InputCount].Span := R;
        Loop.WideInputs[InputCount].Offset := Offset;
        if Mask = 15 then
          LastLoad[Dest] := InputCount
        else
          LastLoad[Dest] := -1;
        Inc(InputCount);
        Exit(True);
      end;
  end;


begin
  FillChar(TermAt, SizeOf(TermAt), $FF);
  FillChar(Delta, SizeOf(Delta), 0);
  FillChar(LastLoad, SizeOf(LastLoad), $FF);
  TermCount := 0;
  MathCount := 0;
  InputCount := 0;
  OutputCount := 0;
  ImmediateCount := 0;
  var ImmediateReg := -1;
  var LastWrite := -1;
  for var I := 0 to Loop.PairCount - 1 do
  begin
    var Lower := Loop.Words[I * 2];
    var Upper := Loop.Words[I * 2 + 1];
    if (Upper and $80000000) <> 0 then
      Continue;
    var P: TPS2VUPair;
    DecodePair(P, Lower, Upper);
    if (Upper <> $2FF) or (P.L.Dest > 0) then
      LastWrite := I;
  end;
  for var I := 0 to Loop.PairCount - 1 do
  begin
    var Lower := Loop.Words[I * 2];
    var Upper := Loop.Words[I * 2 + 1];
    if (Upper and $80000000) <> 0 then
    begin
      if ImmediateCount = Length(Loop.WideImmediate) then
        Exit;
      ImmediateReg := 33 + ImmediateCount;
      for var G := 0 to 3 do
        for var K := 0 to 3 do
          Loop.WideImmediate[ImmediateCount][G].UW[K] := Lower;
      Inc(ImmediateCount);
      Continue;
    end;
    if TermCount >= High(Terms) then
      Exit;
    if Lower <> $8000033C then
    begin
      // A lower write is prepared before the upper only if it cannot
      // change an operand or the destination of that upper half.
      if Upper <> $2FF then
      begin
        var P: TPS2VUPair;
        DecodePair(P, Lower, Upper);
        if (P.L.Dest > 0) and ((P.L.Dest = P.U.S1) or (P.L.Dest = P.U.S2) or (P.L.Dest = P.U.Dest)) then
          Exit;
      end;
      var Special := -1;
      if (Lower and $FE00003C) = $8000003C then
        Special := Integer(((Lower shr 4) and $7C) or (Lower and 3));
      if (Lower shr 25 = $00) or (Special = $34) then
      begin
        if not ReadInput(Lower, Special = $34) then
          Exit;
      end
      else if (Lower shr 25 = $01) or (Special = $35) then
      begin
        if (MathCount = 0) or (OutputCount = Loop.WriteCount) or (((Lower shr 21) and 15) <> 15) then
          Exit;
        var Reg := Integer((Lower shr 11) and 31);
        var Slot := Reg;
        // A paired store also observes its source before the upper write.
        if (I < LastWrite) or (Upper <> $2FF) then
        begin
          Slot := 53 + OutputCount;
          AddCopy(Reg, Slot, 15);
        end;
        Loop.WideOutputs[OutputCount] := Slot;
        Inc(OutputCount);
        if Special = $35 then
          Inc(Delta[(Lower shr 16) and 15]);
      end
      else if Special = $30 then
      begin
        var Dest := Integer((Lower shr 16) and 31);
        var Mask := (Lower shr 21) and 15;
        if (Dest > 0) and (Mask <> 0) then
        begin
          AddCopy((Lower shr 11) and 31, Dest, Mask);
          LastLoad[Dest] := -1;
        end;
      end
      else if Lower shr 25 = $08 then
        Inc(Delta[(Lower shr 16) and 15], Integer((Lower and $7FF) or ((Lower shr 10) and $7800)))
      else if (Lower shr 25 = $40) and ((Lower and 63) = $32) then
      begin
        var Offset := Integer((Lower shr 6) and 31);
        if Offset >= 16 then
          Dec(Offset, 32);
        Inc(Delta[(Lower shr 16) and 15], Offset);
      end
      else if (I <> Loop.PairCount - 2) or (Upper <> $2FF) then
        Exit;
    end;
    var F := Upper and $3F;
    var Acc := F >= $3C;
    if Acc then
      F := ((Upper shr 4) and $7C) or (Upper and 3);
    if Acc and (F = $2F) then
      Continue;
    if (InputCount = 0) and (Loop.CarriedCount = 0) then
      Exit;
    var Term: PPS2VUWideLoopTerm := @Terms[TermCount];
    Term^ := Default(TPS2VUWideLoopTerm);
    var Fs := Integer((Upper shr 11) and 31);
    var Ft := Integer((Upper shr 16) and 31);
    var Fd := Integer((Upper shr 6) and 31);
    var Mask := (Upper shr 21) and 15;
    if Mask = 0 then
      Exit;
    Term.SourceA := Fs * 64;
    Term.SourceB := Ft * 64;
    Term.Broadcast := 4;
    if Acc and (F in [$10, $14]) then
    begin
      // Native fixed conversion reads every host lane even for a masked
      // guest write, so require full liveness for its entire operand.
      if Mask <> 15 then
        Exit;
      Fd := Ft;
      if F = $10 then
        Term.Operation := 6
      else
        Term.Operation := 4;
    end
    else
    begin
      if F in [$00..$1B] then
        Term.Broadcast := Upper and 3
      else if F in [$1D..$1F, $22, $23] then
      begin
        if ImmediateReg < 0 then
          Exit;
        Term.SourceB := ImmediateReg * 64;
      end;
      if not Acc and (F in [$10..$17,$1D,$1F,$2B,$2F]) then
        Term.Operation := 2 + Ord(F in [$10..$13,$1D,$2B])
      else
      begin
        if F in [$00..$07, $22, $28, $2C] then
          Term.Operation := 7 + 8 * Ord(F in [$04..$07, $2C])
        else if F in [$08..$0F,$18..$1B,$1E,$23,$29,$2A,$2D] then
          Term.Operation := Ord(F in [$08..$0F,$23,$29,$2D]) + 8 * Ord(F in [$0C..$0F,$2D])
        else
          Exit;
        if Acc then
          Fd := 32;
      end;
    end;
    if Fd = 0 then
      Term.Destination := $FFFFFFFF
    else
    begin
      Term.Destination := Fd * 64;
      if Fd < 32 then
        LastLoad[Fd] := -1;
    end;
    Term.Mask := LaneMask(Mask);
    // A general original ADD fallback can set host precision even in an
    // unwritten lane. Its sticky bit must already be present when the
    // wide path avoids that fallback or sanitizes inactive operands.
    if (Term.Operation >= 7) or ((Term.Operation = 1) and (Mask <> 15)) then
      Loop.WideNeedsPrecision := True;
    TermAt[I] := TermCount;
    Inc(TermCount);
    Inc(MathCount);
  end;
  if (MathCount < 32) or (InputCount = 0) or (OutputCount <> Loop.WriteCount) then
    Exit;
  // Carried values are independent only when the previous turn's final
  // write is a complete affine load. The existing memory proof ensures
  // gathering these bytes before replay observes the original version.
  for var I := 0 to Loop.CarriedCount - 1 do
  begin
    var Load := LastLoad[Loop.Carried[I]];
    if Load < 0 then
      Exit;
    Loop.WideCarryInputs[I] := Load;
  end;
  CertifyNumericalTerms(Slice(Terms, TermCount), 64, $1111);
  Loop.WideInputCount := InputCount;
  Loop.WideImmediateCount := ImmediateCount;
  PlanInitialSlots;
  SetLength(Loop.WideTerms, TermCount);
  Move(Terms[0], Loop.WideTerms[0], TermCount * SizeOf(TPS2VUWideLoopTerm));
  PlanFinal;
  for var K := 0 to Loop.CarriedCount - 1 do
  begin
    var Input := Loop.WideInputs[Loop.WideCarryInputs[K]];
    var G := Loop.WideGatherCount;
    Loop.WideGather[G].Slot := Loop.Carried[K] * 64;
    Loop.WideGather[G].Offset := Input.Offset * 16;
    Loop.WideGather[G].Stride := Loop.Reads[Input.Span].Count * 16;
    Loop.WideGather[G].Previous := 1;
    Loop.WideGather[G].Span := Input.Span;
    Inc(Loop.WideGatherCount);
  end;
  for var K := 0 to Loop.WideInputCount - 1 do
  begin
    var Input := Loop.WideInputs[K];
    var G := Loop.WideGatherCount;
    Loop.WideGather[G].Slot := Input.Reg * 64;
    Loop.WideGather[G].Offset := Input.Offset * 16;
    Loop.WideGather[G].Stride := Loop.Reads[Input.Span].Count * 16;
    Loop.WideGather[G].Previous := 0;
    Loop.WideGather[G].Span := Input.Span;
    Inc(Loop.WideGatherCount);
  end;
end;
{$ENDIF}

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
type
  TLoopMemoHeader = packed record
    Trips, CSR, Booth, Status, StatusBase, MAC, MACBase, Padding: Cardinal;
  end;
  TLoopMemoKey = packed record
    Header: TLoopMemoHeader;
    Values: array[0..95] of TPS2Reg128;
  end;
  TLoopMemoEntry = record
    Valid: Boolean;
    Hash: UInt64;
    Trips, Status, StatusBase, MAC, MACBase, CSR: Cardinal;
  end;
  PLoopMemoEntry = ^TLoopMemoEntry;
  TLoopFinalHeader = packed record
    I, Clip, ClipBase, ClipVisible, LazyMAC, Q, P, R: Cardinal;
    ACC: TPS2Reg128;
  end;
  TLoopFinalKey = packed record
    Header: TLoopFinalHeader;
    Values: array[0..46] of TPS2Reg128;
  end;
  TLoopFinalEntry = record
    Valid: Boolean;
    ACC: TPS2Reg128;
    I, Status, StatusBase, MAC, MACBase, CSR: Cardinal;
    FlagMAC, FlagStatus: array[0..3] of Cardinal;
    FlagReady: array[0..3] of Integer;
    LoadReg, BranchReg: Integer;
    LoadOffset, BranchOffset: Word;
  end;
  PLoopFinalEntry = ^TLoopFinalEntry;
  TLoopWholeKey = packed record
    Middle: TLoopMemoHeader;
    Final: TLoopFinalHeader;
    Values: array[0..143] of TPS2Reg128;
  end;
  TLoopWholeEntry = record
    State: TLoopFinalEntry;
    Hash: UInt64;
    Trips: Integer;
  end;
  PLoopWholeEntry = ^TLoopWholeEntry;


  TPS2LoopMemo = class
  public
    Entries: TArray<TLoopMemoEntry>;
    Payload: TBytes;
    KeyBytes, OutputBytes, Stride: Integer;
    WindowCount, WindowHits, WindowWide, Cooldown: Integer;
    FinalGoodWindows: Integer;
    ReuseFinal, FinalDisabled: Boolean;
    FinalEntries: TArray<TLoopFinalEntry>;
    FinalPayload: TBytes;
    FinalKeyBytes, FinalStride: Integer;
    WholeEntries: TArray<TLoopWholeEntry>;
    WholePayload: TBytes;
    WholeKeyBytes, WholeStride, WholeWindow, WholeHits: Integer;
    WholeDisabled, WholeSuspendRequested: Boolean;
    WideKernel: TPS2VUWideKernel;
    WideKernelTried: Boolean;
    constructor Create(Loop: TPS2VUIndependentLoopPlan);
    destructor Destroy; override;
    procedure Observe(Hit: Boolean);
    procedure ObserveWhole(Hit: Boolean);
  end;

constructor TPS2LoopMemo.Create(Loop: TPS2VUIndependentLoopPlan);
begin
  inherited Create;
  SetLength(Entries, 8192);
  KeyBytes := SizeOf(TLoopMemoHeader) + (Loop.LiveVFCount + Loop.ReadQuads * 5) * 16;
  OutputBytes := Loop.WriteCount * 5 * 16;
  Stride := KeyBytes + OutputBytes + Loop.CarriedCount * 16;
  SetLength(Payload, Length(Entries) * Stride);
end;

destructor TPS2LoopMemo.Destroy;
begin
  WideKernel.Free;
  inherited;
end;

procedure TPS2LoopMemo.Observe(Hit: Boolean);
begin
  Inc(WindowCount);
  if Hit then
    Inc(WindowHits);
  if WindowCount = 1024 then
  begin
    // A final-turn lookup runs only after a complete middle hit. The
    // whole-loop cache probes every eligible entry and needs more reuse.
    if WindowHits >= 256 then
      ReuseFinal := True;
    if FinalGoodWindows < 2 then
      if WindowHits >= 512 then
        Inc(FinalGoodWindows)
      else
        FinalGoodWindows := 0;
    // When most probes already execute the wide kernel, give it the
    // first turn too. Resume sampling after the usual bounded cooldown.
    if (WindowHits < 128) or (WindowWide > 512) then
      Cooldown := 4096;
    WindowWide := 0;
    WindowCount := 0;
    WindowHits := 0;
  end;
end;

procedure TPS2LoopMemo.ObserveWhole(Hit: Boolean);
begin
  Inc(WholeWindow);
  if Hit then
    Inc(WholeHits);
  if WholeWindow = 1024 then
  begin
    if WholeHits < 128 then
      WholeSuspendRequested := True;
    WholeWindow := 0;
    WholeHits := 0;
  end;
end;

// Independent plans are built only for AVX-512. Overlap VF08 to cover
// exactly VF01..VF31 without testing the constant register's deadline.
function LoopRegistersReady(Ready: PInt64; Cycles: Int64): Boolean;
asm
        .NOFRAME
        vmovdqu64 zmm1, [rcx + 8]
        vmovdqu64 zmm2, [rcx + 128]
        vpbroadcastq zmm0, rdx
        vpmaxsq zmm1, zmm1, [rcx + 64]
        vpmaxsq zmm2, zmm2, [rcx + 192]
        vpmaxsq zmm1, zmm1, zmm2
        vpcmpq  k1, zmm1, zmm0, 6
        kortestw k1, k1
        sete    al
        vzeroupper
end;

function LoopLaneMAC(Zero, Sign: Cardinal; Group: Integer): Cardinal; inline;
const
  // Vector lane zero is the high bit of each guest flag group.
  Reverse: array[0..15] of Byte = (0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15);
begin
  var Shift := Group * 4;
  Result := Reverse[(Zero shr Shift) and 15] or (Cardinal(Reverse[(Sign shr Shift) and 15]) shl 4);
end;

// The hash only chooses a slot. The complete original bytes are compared
// on every possible hit, including host controls and incoming flags.
function LoopMemoHash(Key: Pointer; Bytes: Integer): UInt64;
asm
        .NOFRAME
        mov     rax, $9E3779B185EBCA87
        mov     r8, $C2B2AE3D27D4EB4F
        mov     r9, $165667B19E3779F9
        mov     r10, $85EBCA77C2B2AE63
        mov     r11, $100000001B3
        mov     edx, edx
        xor     rax, rdx
        shr     edx, 3
        cmp     edx, 4
        jb      @@Tail
@@Next:
        xor     rax, [rcx]
        xor     r8, [rcx + 8]
        xor     r9, [rcx + 16]
        xor     r10, [rcx + 24]
        imul    rax, r11
        imul    r8, r11
        imul    r9, r11
        imul    r10, r11
        add     rcx, 32
        sub     edx, 4
        cmp     edx, 4
        jae     @@Next
@@Tail:
        test    edx, edx
        jz      @@Mix
        xor     rax, [rcx]
        imul    rax, r11
        cmp     edx, 1
        je      @@Mix
        xor     r8, [rcx + 8]
        imul    r8, r11
        cmp     edx, 2
        je      @@Mix
        xor     r9, [rcx + 16]
        imul    r9, r11
@@Mix:
        rol     r8, 13
        rol     r9, 27
        rol     r10, 41
        xor     rax, r8
        xor     rax, r9
        xor     rax, r10
        mov     rdx, rax
        shr     rdx, 33
        xor     rax, rdx
        mov     r11, $FF51AFD7ED558CCD
        imul    rax, r11
        mov     rdx, rax
        shr     rdx, 33
        xor     rax, rdx
        mov     r11, $C4CEB9FE1A85EC53
        imul    rax, r11
        mov     rdx, rax
        shr     rdx, 33
        xor     rax, rdx
end;

procedure LoopMemoCSR(Value: Cardinal);
asm
        .NOFRAME
        mov     [rsp + 8], ecx
        ldmxcsr [rsp + 8]
end;

// Consecutive original stores are contiguous in the private payload and
// in their destination span. Keep span and turn order unchanged.
procedure ReplayLoopStores(Loop: TPS2VUIndependentLoopPlan; Data: PByte; Values: PPS2Reg128;
  const Bases: array of Integer; FirstTurn, Turns: Integer);
var
  Address: array[0..2] of PByte;
  Stride: array[0..2] of Integer;
begin
  for var W := 0 to Loop.WriteSpanCount - 1 do
  begin
    Stride[W] := Loop.VIDelta[Loop.Writes[W].Reg] * 16;
    Address[W] := Data + Bases[W] * 16 + FirstTurn * Stride[W];
  end;
  if Loop.LinearStores then
  begin
    Move(Values^, Address[Loop.WriteRuns[0].Span]^, Turns * Loop.WriteCount * 16);
    Exit;
  end;
  for var T := 0 to Turns - 1 do
  begin
    for var N := 0 to Loop.WriteRunCount - 1 do
    begin
      var R := Loop.WriteRuns[N];
      if R.Bytes = 16 then
        Move(Values[R.First], (Address[R.Span] + R.ByteOffset)^, 16)
      else
        Move(Values[R.First], (Address[R.Span] + R.ByteOffset)^, R.Bytes);
    end;
    Inc(Values, Loop.WriteCount);
    for var W := 0 to Loop.WriteSpanCount - 1 do
      Inc(Address[W], Stride[W]);
  end;
end;

procedure CaptureLoopStores(Loop: TPS2VUIndependentLoopPlan; Data: PByte; Values: PPS2Reg128;
  const Bases: array of Integer; Turns: Integer);
var
  Address: array[0..2] of PByte;
  Stride: array[0..2] of Integer;
begin
  for var W := 0 to Loop.WriteSpanCount - 1 do
  begin
    Stride[W] := Loop.VIDelta[Loop.Writes[W].Reg] * 16;
    Address[W] := Data + Bases[W] * 16;
  end;
  if Loop.LinearStores then
  begin
    Move(Address[Loop.WriteRuns[0].Span]^, Values^, Turns * Loop.WriteCount * 16);
    Exit;
  end;
  for var T := 0 to Turns - 1 do
  begin
    for var N := 0 to Loop.WriteRunCount - 1 do
    begin
      var R := Loop.WriteRuns[N];
      if R.Bytes = 16 then
        Move((Address[R.Span] + R.ByteOffset)^, Values[R.First], 16)
      else
        Move((Address[R.Span] + R.ByteOffset)^, Values[R.First], R.Bytes);
    end;
    Inc(Values, Loop.WriteCount);
    for var W := 0 to Loop.WriteSpanCount - 1 do
      Inc(Address[W], Stride[W]);
  end;
end;

// A miss uses the original native bodies and their original budget. A
// private cut is checked only at the already proven loop tail.
function TPS2VUCore.ExecuteLoopSlice(Loop: TPS2VUIndependentLoopPlan;
  FromPair, Cut, Limit: Integer; out Invalid: Boolean): Integer;
begin
  var Context := Default(TPS2VURun);
  Context.Count := FromPair;
  Context.Limit := Limit;
  Context.LoopCut := Cut;
  FJit.InvokeKeeping(FPairs[Loop.HeadPC shr 3].Native, NativeUInt(Self), NativeUInt(@Context));
  Invalid := Context.Invalid;
  Result := Context.Count;
end;

function TPS2VUCore.TryLoopMemo(Run: PPS2VURun; Loop: TPS2VUIndependentLoopPlan): NativeUInt;
var
  Key: TLoopMemoKey;
  ReadFirst: array[0..2] of Integer;
  WriteFirst, WriteLast: array[0..2] of Integer;
  Middle: Integer;
  CSR: Cardinal;
  PreparedFinal: TLoopFinalEntry;
  PreparedValues: array[0..50] of TPS2Reg128;
  Fused: Boolean;

  function CanReplay(Trips: Integer; AllNative: Boolean): Boolean;
  begin
    Result := False;
    if (Run.Limit - Run.Count <= Trips * Loop.PairCount + Length(LoopTrace))
      or FKickPending or S.BranchPending or S.EndPending or (S.FlagQCount <> 0) or (S.ClipQCount <> 0)
      or (S.QDelay <> 0) or (S.PDelay <> 0) or (FPairs[Loop.HeadPC shr 3].Native = nil)
      or (FPairs[Loop.TailPC shr 3].Native = nil) then
      Exit;
    CSR := ReadHostMXCSR;
    if (CSR and $7F80) <> $1F80 then
      Exit;
    if not LoopRegistersReady(@FReadyAny[0], S.Cycles) then
      Exit;
    if not CompareMem(FCode + Loop.HeadPC, @Loop.Words[0], Loop.PairCount * 8) then
      Exit;
    if AllNative or (Loop.BodyCount > 2) then
      for var B := 0 to Loop.BodyCount - 1 do
      begin
        var Slot := (Loop.HeadPC shr 3) + Cardinal(B * PS2VUPlanPairs);
        var Entry := FBlockMap.FastEntries[Slot];
        if (FPairs[Slot].Native = nil) or (Entry.Body = nil) or (Entry.Body <> FBodies[Slot])
          or (Entry.MinBudget <> Length(LoopTrace) + Min(PS2VUPlanPairs, Loop.PairCount - B * PS2VUPlanPairs))
          or (Entry.Generation < 0) or (FBlockGens[Entry.Generation] <> FCodeGen) then
          Exit;
      end;
    for var W := 0 to Loop.WriteSpanCount - 1 do
    begin
      var Span := Loop.Writes[W];
      WriteFirst[W] := (Integer(FVI[Span.Reg]) + Span.First) and $3FF;
      WriteLast[W] := WriteFirst[W] + (Trips - 1) * Loop.VIDelta[Span.Reg] + Span.Last - Span.First;
      if WriteLast[W] >= 1024 then
        Exit;
      for var V := 0 to W - 1 do
        if (WriteFirst[W] <= WriteLast[V]) and (WriteFirst[V] <= WriteLast[W]) then
          Exit;
    end;
    for var I := 0 to Loop.ReadCount - 1 do
    begin
      var Span := Loop.Reads[I];
      ReadFirst[I] := (Integer(FVI[Span.Reg]) + Span.First) and $3FF;
      var Last := ReadFirst[I] + Trips * Span.Count - 1;
      if Last >= 1024 then
        Exit;
      for var W := 0 to Loop.WriteSpanCount - 1 do
      begin
        var Dest := Loop.Writes[W];
        if Span.Reg = Dest.Reg then
        begin
          // The static order proof assumes the same unwrapped origin.
          if WriteFirst[W] - ReadFirst[I] <> Dest.First - Span.First then
            Exit;
        end
        else if (ReadFirst[I] <= WriteLast[W]) and (WriteFirst[W] <= Last) then
          Exit;
      end;
    end;
    // Affine replays bypass the ordinary native RAM instructions. Include
    // every touched input and output region in the VIF launch key.
    if (FReuse <> nil) and (TVUReuse(FReuse).FRecording <> nil) then
    begin
      for var I := 0 to Loop.ReadCount - 1 do
        FillChar(FTouched[ReadFirst[I]], Trips * Loop.Reads[I].Count, 1);
      for var W := 0 to Loop.WriteSpanCount - 1 do
        FillChar(FTouched[WriteFirst[W]], WriteLast[W] - WriteFirst[W] + 1, 1);
    end;
    Result := True;
  end;

  procedure TouchMemo;
  begin
    // Retain a bounded cache for each frequently alternating loop plan.
    // Only a new plan beyond this capacity evicts the least recently used.
    if FLoopMemoPlans[0] <> Loop then
    begin
      var Position := High(FLoopMemoPlans);
      while (Position > 0) and (FLoopMemoPlans[Position] <> Loop) do
        Dec(Position);
      if Position = 0 then
      begin
        Position := High(FLoopMemoPlans);
        if FLoopMemoPlans[Position] <> nil then
          FreeAndNil(FLoopMemoPlans[Position].Memo);
      end;
      for var I := Position downto 1 do
        FLoopMemoPlans[I] := FLoopMemoPlans[I - 1];
      FLoopMemoPlans[0] := Loop;
    end;
  end;

  function FindFinalEntry(Memo: TPS2LoopMemo; Index: Integer; out Hit: Boolean): PLoopFinalEntry;
  begin
    Result := nil;
    Hit := False;
    if (Length(Memo.WholeEntries) <> 0) or not Memo.ReuseFinal or Memo.FinalDisabled or (Loop.FinalLoadSource <= 0) or
      (Loop.FinalBranchSource <= 0) or (S.BranchTarget <> Loop.HeadPC) or (FJitLazyMAC <> 0) then
      Exit;
    if Length(Memo.FinalEntries) = 0 then
    begin
      try
        Memo.FinalKeyBytes := SizeOf(TLoopFinalHeader) + (Loop.FinalKeyRegCount + Loop.ReadQuads) * 16;
        Memo.FinalStride := Memo.FinalKeyBytes + (Loop.FinalWrittenCount + Loop.WriteCount) * 16;
        SetLength(Memo.FinalEntries, Length(Memo.Entries));
        SetLength(Memo.FinalPayload, Length(Memo.Entries) * Memo.FinalStride);
      except
        on E: EOutOfMemory do
        begin
          SetLength(Memo.FinalEntries, 0);
          SetLength(Memo.FinalPayload, 0);
          Memo.FinalDisabled := True;
        end;
      end;
      LoopMemoCSR(CSR);
      if Memo.FinalDisabled then
        Exit;
    end;
    var Key: TLoopFinalKey;
    Key.Header.I := S.I;
    Key.Header.Clip := S.Clip;
    Key.Header.ClipBase := S.ClipBase;
    Key.Header.ClipVisible := FClipVisible;
    Key.Header.LazyMAC := FJitLazyMAC;
    Key.Header.Q := S.Q;
    Key.Header.P := S.P;
    Key.Header.R := S.R;
    Key.Header.ACC := S.ACC;
    for var N := 0 to Loop.FinalKeyRegCount - 1 do
      Key.Values[N] := FVF[Loop.FinalKeyRegs[N]];
    var At := Loop.FinalKeyRegCount;
    for var N := 0 to Loop.ReadCount - 1 do
    begin
      var Count := Loop.Reads[N].Count;
      Move((FData + (ReadFirst[N] + Middle * Count) * 16)^, Key.Values[At], Count * 16);
      Inc(At, Count);
    end;
    var Payload: PByte := @Memo.FinalPayload[Index * Memo.FinalStride];
    Result := @Memo.FinalEntries[Index];
    Hit := Result.Valid and CompareMem(Payload, @Key, Memo.FinalKeyBytes);
    if not Hit then
    begin
      Result.Valid := False;
      Move(Key, Payload^, Memo.FinalKeyBytes);
    end;
  end;

  procedure ReplayFinal(Final: PLoopFinalEntry; Values: PPS2Reg128; FirstTurn, Turns: Integer);
  begin
    var Start := S.Cycles + Int64(Turns - 1) * Loop.TurnCycles;
    ReplayLoopStores(Loop, FData, Values, WriteFirst, FirstTurn, Turns);
    for var N := 0 to Loop.VIChangeCount - 1 do
    begin
      var R := Loop.VIChanges[N];
      FVI[R] := Word(Integer(FVI[R]) + Turns * Loop.VIDelta[R]);
    end;
    for var N := 0 to Loop.FinalWrittenCount - 1 do
    begin
      var R := Loop.FinalWrittenRegs[N];
      var Mask := Loop.FinalWrittenMasks[N];
      var Value := Values[Turns * Loop.WriteCount + N];
      if Mask = 15 then
        FVF[R] := Value
      else
        for var K := 0 to 3 do
          if (Mask and FieldBit(K)) <> 0 then
            FVF[R].UW[K] := Value.UW[K];
    end;
    S.ACC := Final.ACC;
    S.I := Final.I;
    S.Status := Final.Status;
    S.StatusBase := Final.StatusBase;
    S.MAC := Final.MAC;
    S.MACBase := Final.MACBase;
    for var K := 0 to 3 do
    begin
      S.FlagQMAC[K] := Final.FlagMAC[K];
      S.FlagQStatus[K] := Final.FlagStatus[K];
      S.FlagQReady[K] := Start + Final.FlagReady[K];
    end;
    for var N := 0 to Loop.FinalReadyCount - 1 do
    begin
      var R := Loop.FinalReady[N];
      if R.Field = 4 then
        FReadyAny[R.Reg] := Start + R.Offset
      else
        FReady[R.Reg, R.Field] := Start + R.Offset;
    end;
    FLoadReg := Final.LoadReg;
    FBranchReg := Final.BranchReg;
    FLoadOld := Word(Integer(FVI[Loop.FinalLoadSource]) + Final.LoadOffset);
    FBranchOld := Word(Integer(FVI[Loop.FinalBranchSource]) + Final.BranchOffset);
    FClipVisible := S.ClipBase;
    FJitLazyMAC := 0;
    S.TPC := (Loop.HeadPC + Cardinal(Loop.PairCount * 8)) and FCodeMask;
    S.BranchTarget := Loop.HeadPC;
    Inc(S.Cycles, Int64(Turns) * Loop.TurnCycles);
    Inc(Executed, Turns * Loop.PairCount);
    Inc(FJitFastPairs, Turns * Loop.PairCount);
    Run.PC := (Loop.HeadPC + Cardinal((Loop.PairCount - 1) * 8)) and FCodeMask;
    Run.Branching := False;
    Run.Target := S.BranchTarget;
    Run.Ending := False;
    LoopMemoCSR(Final.CSR);
  end;

  function TryWholeMemo(Trips: Integer): Boolean;
  begin
    Result := False;
    if (Trips < 4) or (Trips > 7) then
      Exit;
    Run.FinalMemoPlan := nil;
    if (Loop.Memo = nil) or not Loop.WholeMemorySafe or (Loop.FinalLoadSource <= 0) or
      (Loop.FinalBranchSource <= 0) or (FJitLazyMAC <> 0) then
      Exit;
    var Memo := TPS2LoopMemo(Loop.Memo);
    if (Memo.FinalGoodWindows < 2) or Memo.WholeDisabled then
      Exit;
    if Memo.WholeSuspendRequested then
    begin
      // The preceding group's original tail has already retired. Drop
      // its cold whole-cache payload and require fresh middle reuse.
      var SavedCSR := ReadHostMXCSR;
      SetLength(Memo.WholeEntries, 0);
      SetLength(Memo.WholePayload, 0);
      Memo.WholeSuspendRequested := False;
      Memo.FinalGoodWindows := 0;
      LoopMemoCSR(SavedCSR);
      Exit;
    end;
    if not CanReplay(Trips, True) then
      Exit;
    TouchMemo;
    if Length(Memo.WholeEntries) = 0 then
    begin
      try
        Memo.WholeKeyBytes := SizeOf(TLoopMemoHeader) + SizeOf(TLoopFinalHeader) +
          (Loop.LiveVFCount + Loop.FinalKeyRegCount + 7 * Loop.ReadQuads) * 16;
        Memo.WholeStride := Memo.WholeKeyBytes + (7 * Loop.WriteCount + Loop.FinalWrittenCount) * 16;
        SetLength(Memo.WholeEntries, 2048);
        SetLength(Memo.WholePayload, Length(Memo.WholeEntries) * Memo.WholeStride);
      except
        on E: EOutOfMemory do
        begin
          SetLength(Memo.WholeEntries, 0);
          SetLength(Memo.WholePayload, 0);
          Memo.WholeDisabled := True;
        end;
      end;
      if not Memo.WholeDisabled then
      begin
        // One lookup now covers the original first, middle and final turns.
        // Retain the small original middle cache for whole-key refusals.
        SetLength(Memo.FinalEntries, 0);
        SetLength(Memo.FinalPayload, 0);
      end;
      LoopMemoCSR(CSR);
      if Memo.WholeDisabled then
        Exit;
    end;
    var Key: TLoopWholeKey;
    Key.Middle.Trips := Trips;
    Key.Middle.CSR := CSR;
    Key.Middle.Booth := Ord(PS2MulLostBit);
    Key.Middle.Status := S.Status;
    Key.Middle.StatusBase := S.StatusBase;
    Key.Middle.MAC := S.MAC;
    Key.Middle.MACBase := S.MACBase;
    Key.Middle.Padding := 0;
    Key.Final.I := S.I;
    Key.Final.Clip := S.Clip;
    Key.Final.ClipBase := S.ClipBase;
    Key.Final.ClipVisible := FClipVisible;
    Key.Final.LazyMAC := FJitLazyMAC;
    Key.Final.Q := S.Q;
    Key.Final.P := S.P;
    Key.Final.R := S.R;
    Key.Final.ACC := S.ACC;
    var At := 0;
    for var N := 0 to Loop.LiveVFSpanCount - 1 do
    begin
      Move(FVF[Loop.LiveVFFirst[N]], Key.Values[At], Loop.LiveVFLength[N] * 16);
      Inc(At, Loop.LiveVFLength[N]);
    end;
    for var N := 0 to Loop.FinalKeyRegCount - 1 do
    begin
      Key.Values[At] := FVF[Loop.FinalKeyRegs[N]];
      Inc(At);
    end;
    for var N := 0 to Loop.ReadCount - 1 do
    begin
      var Quads := Trips * Loop.Reads[N].Count;
      Move((FData + ReadFirst[N] * 16)^, Key.Values[At], Quads * 16);
      Inc(At, Quads);
    end;
    var Bytes := SizeOf(TLoopMemoHeader) + SizeOf(TLoopFinalHeader) + At * 16;
    var Hash := LoopMemoHash(@Key, Bytes);
    var Index := Integer(Hash and UInt64(Length(Memo.WholeEntries) - 1));
    var Entry: PLoopWholeEntry := @Memo.WholeEntries[Index];
    var Payload: PByte := @Memo.WholePayload[Index * Memo.WholeStride];
    var Hit := Entry.State.Valid and (Entry.Hash = Hash) and (Entry.Trips = Trips) and CompareMem(Payload, @Key, Bytes);
    Memo.ObserveWhole(Hit);
    if Hit then
    begin
      ReplayFinal(@Entry.State, PPS2Reg128(Payload + Memo.WholeKeyBytes), 0, Trips);
      Run.Count := Run.Count + Trips * Loop.PairCount;
      Run.CarryKnown := 0;
      Run.LoopSeen := False;
      Run.LoopTailPlan := Loop;
      Run.LoopTailCount := Run.Count;
      Result := True;
      Exit;
    end;
    Entry.State.Valid := False;
    Entry.Hash := Hash;
    Entry.Trips := Trips;
    Move(Key, Payload^, Bytes);
    Run.FinalMemoPlan := Loop;
    Run.FinalMemoIndex := Index;
    Run.FinalTrips := Trips;
    Run.FinalStartCount := Run.Count;
    Run.FinalEndCount := Run.Count + Trips * Loop.PairCount;
    Run.FinalStartCycle := S.Cycles;
    Run.FinalFastBefore := FJitFastPairs;
    for var W := 0 to Loop.WriteSpanCount - 1 do
      Run.FinalWriteFirst[W] := WriteFirst[W];
  end;

  function PrepareWideRemaining(Values, Carried: PPS2Reg128; out State: TLoopMemoEntry;
    FinalValues: PPS2Reg128; out Final: TLoopFinalEntry; out Fused: Boolean; Whole: Boolean = False): Boolean;
  var
    VF: array[0..72] of TPS2VUWideVF;
    Flags: TPS2VUWideLoopFlags;
    Capture: TPS2VUWideCompactContext;
    Words: array[0..PS2VUPlanPairs * PS2VULoopBodies - 1] of Cardinal;
    FinalWords: TPS2VUWideFinalWords;
    NativePrefix: Boolean;
    GatherContext: TPS2VUWideGatherContext;
    Kernel: TPS2VUWideKernel;

    procedure Gather(First, Count: Integer);
    begin
      if Loop.WideResetCount <> 0 then
        PS2WideLoopInit(@VF[0], @FVF[0], @Loop.WideReset[0], Loop.WideResetCount);
      GatherContext.First := First;
      GatherContext.Count := Count;
      if Kernel = nil then
        PS2WideLoopGather(@VF[0], @Loop.WideGather[0], Loop.WideGatherCount, @GatherContext);
    end;

    function RunWide(Compact: Boolean): Boolean;
    begin
      if Kernel = nil then
      begin
        if Compact then
          Exit(PS2WideLoopCompact(@VF[0], @Loop.WideTerms[0], Length(Loop.WideTerms), Capture));
        Exit(PS2WideLoopRun(@VF[0], @Loop.WideTerms[0], Length(Loop.WideTerms), Flags));
      end;
      if not Compact then
        Capture.Words := nil;
      Result := Kernel.Run(@VF[0], Capture, @GatherContext);
      if Result and not Compact then
        Flags := Capture.Flags;
    end;

    function StickyGroups(Zero, Sign, Mask: Cardinal): Cardinal;
    begin
      Result := Ord((Zero and Mask) <> 0) or (Ord((Sign and Mask) <> 0) shl 1);
    end;

    procedure FinishFinal(Group: Integer);
    begin
      var Mask := Cardinal(15) shl (Group * 4);
      var Prefix: Cardinal := 0;
      var At := 0;
      for var K := 0 to 3 do
      begin
        var F := Loop.WideFinal.Flags[K];
        var Current: Cardinal;
        if NativePrefix then
        begin
          Current := FinalWords[K].Current;
          Prefix := FinalWords[K].Prefix;
        end
        else
        begin
          while At <= F.Term do
          begin
            Prefix := Prefix or Words[At];
            Inc(At);
          end;
          Current := Words[F.Term];
        end;
        var MAC := LoopLaneMAC(Current and $FFFF, Current shr 16, Group);
        var Sticky := StickyGroups(Prefix and $FFFF, Prefix shr 16, Mask);
        Final.FlagMAC[F.Slot] := MAC;
        Final.FlagStatus[F.Slot] := (State.Status and $FF0) or (Sticky shl 6) or MACGroups[MAC];
        Final.FlagReady[F.Slot] := F.Ready;
      end;
      Final.MAC := LoopLaneMAC(Flags.LastZero, Flags.LastSign, Group);
      var Sticky := StickyGroups(Flags.ZeroMask, Flags.SignMask, Mask);
      Final.Status := (State.Status and $FF0) or (Sticky shl 6) or MACGroups[Final.MAC];
      Final.MACBase := Final.MAC;
      Final.StatusBase := Final.Status;
      Final.ACC := Capture.ACC[Group];
      Final.I := S.I;
      if Loop.WideImmediateCount <> 0 then
        Final.I := Loop.WideImmediate[Loop.WideImmediateCount - 1][0].UW[0];
      Final.CSR := State.CSR;
      Final.LoadReg := Loop.WideFinal.LoadReg;
      Final.BranchReg := Loop.WideFinal.BranchReg;
      Final.LoadOffset := Loop.WideFinal.LoadOffset;
      Final.BranchOffset := Loop.WideFinal.BranchOffset;
      for var K := 0 to Loop.WriteCount - 1 do
        FinalValues[K] := VF[Loop.WideOutputs[K]][Group];
      for var K := 0 to Loop.FinalWrittenCount - 1 do
        FinalValues[Loop.WriteCount + K] := VF[Loop.FinalWrittenRegs[K]][Group];
    end;

  begin
    Result := False;
    Fused := False;
    if (Length(Loop.WideTerms) = 0) or not PS2VectorAVX512 or (Loop.WideNeedsPrecision and ((CSR and $20) = 0)) then
      Exit;
    var CanFuse := Loop.WideFinal.Valid and ((CSR and $20) <> 0) and (Whole or (S.BranchTarget = Loop.HeadPC))
      and (FJitLazyMAC = 0) and (FClipVisible = S.ClipBase);
    if Whole and not CanFuse then
      Exit;
    var Memo := TPS2LoopMemo(Loop.Memo);
    if not Memo.WideKernelTried then
    begin
      Memo.WideKernelTried := True;
      try
        var Live: TPS2VUWideLivePlan;
        Live.Plain := [];
        for var K := 0 to Loop.WriteCount - 1 do
          Include(Live.Plain, Loop.WideOutputs[K]);
        for var K := 0 to Loop.CarriedCount - 1 do
          Include(Live.Plain, Loop.Carried[K]);
        Live.Compact := Live.Plain;
        if Loop.WideFinal.Valid then
          for var K := 0 to Loop.FinalWrittenCount - 1 do
            Include(Live.Compact, Loop.FinalWrittenRegs[K]);
        if Loop.WideFinal.Valid then
        begin
          var FinalTerms: TPS2VUWideFinalTerms;
          for var K := 0 to High(FinalTerms) do
            FinalTerms[K] := Loop.WideFinal.Flags[K].Term;
          Memo.WideKernel := PS2CreateWideKernel(@Loop.WideTerms[0], Length(Loop.WideTerms), @FinalTerms, @Loop.WideGather[0], Loop.WideGatherCount, @Live);
        end
        else
          Memo.WideKernel := PS2CreateWideKernel(@Loop.WideTerms[0], Length(Loop.WideTerms), nil, @Loop.WideGather[0], Loop.WideGatherCount, @Live);
      finally
        LoopMemoCSR(CSR);
      end;
    end;
    Kernel := Memo.WideKernel;
    NativePrefix := (Kernel <> nil) and Loop.WideFinal.Valid;
    PS2WideLoopInit(@VF[0], @FVF[0], @Loop.WideInitial[0], Loop.WideInitialCount);
    for var I := 0 to Loop.WideImmediateCount - 1 do
      VF[33 + I] := Loop.WideImmediate[I];
    for var K := 0 to Loop.ReadCount - 1 do
      GatherContext.Bases[K] := FData + ReadFirst[K] * 16;
    var Total := Middle + Ord(Whole);
    var Sticky: Cardinal := 0;
    var First := 0;
    var FinalGroup := -1;
    while First < Total do
    begin
      var Count := Min(4, Total - First);
      var CountMiddle := Count;
      if CanFuse and (First + Count = Total) and (Whole or (Count < 4)) then
      begin
        // A middle miss reuses a spare lane. A whole numerical replay
        // includes its final turn in the ordinary one or two vector groups.
        var BeforeCSR := ReadHostMXCSR;
        var GroupCount := Count + Ord(not Whole);
        Gather(First, GroupCount);
        if NativePrefix then
          Capture.Words := @FinalWords[0].Current
        else
          Capture.Words := @Words[0];
        Fused := RunWide(True) and (ReadHostMXCSR = BeforeCSR);
        if Fused then
        begin
          Flags := Capture.Flags;
          FinalGroup := GroupCount - 1;
          if Whole then
            Dec(CountMiddle);
        end
        else
        begin
          if Whole then
          begin
            LoopMemoCSR(CSR);
            Exit;
          end;
          LoopMemoCSR(BeforeCSR);
        end;
      end;
      if not Fused then
      begin
        Gather(First, Count);
        if not RunWide(False) then
        begin
          LoopMemoCSR(CSR);
          Exit;
        end;
      end;
      // Neither a whole computation nor a middle-cache payload may
      // observe sticky host exceptions introduced by an extra turn.
      if Whole and (ReadHostMXCSR <> CSR) then
      begin
        LoopMemoCSR(CSR);
        Fused := False;
        Exit;
      end;
      if CountMiddle > 0 then
      begin
        Sticky := Sticky or StickyGroups(Flags.ZeroMask, Flags.SignMask, (Cardinal(1) shl (CountMiddle * 4)) - 1);
        State.MAC := LoopLaneMAC(Flags.LastZero, Flags.LastSign, CountMiddle - 1);
        for var G := 0 to CountMiddle - 1 do
          for var K := 0 to Loop.WriteCount - 1 do
            Values[(First + G) * Loop.WriteCount + K] := VF[Loop.WideOutputs[K]][G];
      end;
      Inc(First, Count);
      if not Whole and (First = Middle) then
        for var K := 0 to Loop.CarriedCount - 1 do
          Carried[K] := VF[Loop.Carried[K]][Count - 1];
    end;
    State.Status := (S.Status and $FF0) or (Sticky shl 6) or MACGroups[State.MAC];
    State.StatusBase := State.Status;
    State.MACBase := State.MAC;
    State.CSR := ReadHostMXCSR;
    if Fused then
      FinishFinal(FinalGroup);
    Result := True;
  end;

  // A complete numerical group can retire directly on a whole-cache miss
  // or during the middle-cache cooldown. Keep the original whole-entry
  // capture and let refused groups use the original middle-cache path.
  function TryWholeNumerical(Trips: Integer): Boolean;
  begin
    Result := False;
    if (Trips < 4) or (Trips > 7) or not Loop.WideFinal.Valid or not Loop.WholeMemorySafe or
      not PS2VectorAVX512 or (FJitLazyMAC <> 0) or (FClipVisible <> S.ClipBase) then
      Exit;
    if not CanReplay(Trips, True) or ((CSR and $20) = 0) then
      Exit;
    var Memo := TPS2LoopMemo(Loop.Memo);
    Middle := Trips - 1;
    var Values: array[0..170] of TPS2Reg128;
    var State: TLoopMemoEntry;
    var Final: TLoopFinalEntry;
    var WholeFused: Boolean;
    if not PrepareWideRemaining(@Values[0], nil, State, @Values[Middle * Loop.WriteCount], Final, WholeFused, True) then
      Exit;
    Assert(WholeFused);
    TouchMemo;
    if Memo.Cooldown <> 0 then
      Dec(Memo.Cooldown);
    ReplayFinal(@Final, @Values[0], 0, Trips);
    Inc(Run.Count, Trips * Loop.PairCount);
    Run.CarryKnown := 0;
    Run.LoopSeen := False;
    Run.LoopTailPlan := Loop;
    Run.LoopTailCount := Run.Count;
    CompleteFinalMemo(Run, Loop);
    Result := True;
  end;

  procedure RetirePreparedFinal(var Cut: Integer);
  begin
    ReplayFinal(@PreparedFinal, @PreparedValues[0], Middle, 1);
    Inc(Cut, Loop.PairCount);
    Run.Count := Cut;
    Run.LoopTailPlan := Loop;
    Run.LoopTailCount := Cut;
    CompleteFinalMemo(Run, Loop);
  end;

  procedure ReplayMiddle(Output, Carried: PPS2Reg128; const State: TLoopMemoEntry; StoreState: Boolean = True);
  begin
    ReplayLoopStores(Loop, FData, Output, WriteFirst, 0, Middle);
    for var I := 0 to Loop.VIChangeCount - 1 do
    begin
      var R := Loop.VIChanges[I];
      FVI[R] := Word(Integer(FVI[R]) + Middle * Loop.VIDelta[R]);
    end;
    Inc(S.Cycles, Int64(Middle) * Loop.TurnCycles);
    Inc(Executed, Middle * Loop.PairCount);
    Inc(FJitFastPairs, Middle * Loop.PairCount);
    // A validated final hit supplies all written VF fields and final
    // flags itself. There is no observation between the two store runs.
    if not StoreState then
      Exit;
    for var I := 0 to Loop.CarriedCount - 1 do
      FVF[Loop.Carried[I]] := Carried[I];
    S.Status := State.Status;
    S.StatusBase := State.StatusBase;
    S.MAC := State.MAC;
    S.MACBase := State.MACBase;
    LoopMemoCSR(State.CSR);
  end;

begin
  Result := 0;
  if FLoopInside or Loop.MemoDisabled or Assigned(JitProfile) or Assigned(OnRunProgram) or (Length(RunTrace) <> 0) then
    Exit;
  var Counter := SmallInt(Word(FVI[Loop.CounterReg]));
  var Continued := Run.LoopSeen and (Run.LoopPlan = Loop) and (Run.LoopTailPlan = Loop)
    and (Run.Count = Run.LoopStartCount + Loop.PairCount) and (Run.LoopTailCount = Run.Count);
  if Loop.BodyCount > 2 then
    Continued := Continued and (Run.LoopBodyMask = (Cardinal(1) shl Loop.BodyCount) - 1);
  if Continued then
    for var I := 0 to Loop.VIChangeCount - 1 do
    begin
      var R := Loop.VIChanges[I];
      if Word(FVI[R]) <> Run.LoopExpectedVI[R] then
      begin
        Continued := False;
        Break;
      end;
    end;
  var Elapsed := S.Cycles - Run.LoopStartCycle;
  if Continued then
    Inc(Run.LoopVisit)
  else
    Run.LoopVisit := 0;
  if Loop.CounterBeforeBranch then
    Run.LoopSeen := Counter > Loop.CounterStep
  else
    Run.LoopSeen := Counter > 0;
  Run.LoopPlan := Loop;
  if Loop.BodyCount > 2 then
    Run.LoopBodyMask := 0;
  Run.LoopStartCount := Run.Count;
  Run.LoopStartCycle := S.Cycles;
  for var I := 0 to Loop.VIChangeCount - 1 do
  begin
    var R := Loop.VIChanges[I];
    Run.LoopExpectedVI[R] := Word(Integer(FVI[R]) + Loop.VIDelta[R]);
  end;
  if not Continued then
  begin
    if Loop.Memo <> nil then
    begin
      var CurrentMemo := TPS2LoopMemo(Loop.Memo);
      if (CurrentMemo.FinalGoodWindows >= 2) or (CurrentMemo.Cooldown <> 0) then
      begin
        var WholeTrips := (Max(0, Integer(Counter)) + Loop.CounterStep - 1) div Loop.CounterStep;
        if not Loop.CounterBeforeBranch then
          Inc(WholeTrips);
        if (CurrentMemo.FinalGoodWindows >= 2) and TryWholeMemo(WholeTrips) then
          Exit(1);
        if (CurrentMemo.Cooldown <> 0) or ((Run.FinalMemoPlan = Loop) and (Run.FinalTrips = WholeTrips)) then
          if TryWholeNumerical(WholeTrips) then
            Exit(1);
      end;
    end;
    Exit;
  end;
  if (Run.LoopVisit <> 1) or (Elapsed <> Loop.TurnCycles) then
    Exit;
  var Turns := (Max(0, Integer(Counter)) + Loop.CounterStep - 1) div Loop.CounterStep;
  var Trips: Integer;
  if Loop.CounterBeforeBranch then
    Trips := Max(1, Turns)
  else
    Trips := Turns + 1;
  Middle := Trips - 1;
  if (Middle < 2) or (Middle > 5) or not CanReplay(Trips, False) then
    Exit;
  if (Run.FinalMemoPlan <> Loop) or (Run.FinalTrips <= 1) then
    Run.FinalMemoPlan := nil;
  TouchMemo;
  if Loop.Memo = nil then
  begin
    try
      Loop.Memo := TPS2LoopMemo.Create(Loop);
    except
      on E: EOutOfMemory do
        Loop.MemoDisabled := True;
    end;
    LoopMemoCSR(CSR);
    if Loop.MemoDisabled then
      Exit;
  end;
  var Cut := Run.Count + Middle * Loop.PairCount;
  Fused := False;
  var Memo := TPS2LoopMemo(Loop.Memo);
  if Memo.Cooldown <> 0 then
  begin
    Dec(Memo.Cooldown);
    // The wide path needs no key lookup during the memo cooldown.
    var Values: array[0..99] of TPS2Reg128;
    var Carried: array[0..15] of TPS2Reg128;
    var State: TLoopMemoEntry;
    if not PrepareWideRemaining(@Values[0], @Carried[0], State, @PreparedValues[0], PreparedFinal, Fused) then
      Exit;
    ReplayMiddle(@Values[0], @Carried[0], State);
    if Fused then
      RetirePreparedFinal(Cut);
    Run.Count := Cut;
    Run.CarryKnown := 0;
    Run.LoopSeen := False;
    Exit(1);
  end;

  Key.Header.Trips := Middle;
  Key.Header.CSR := CSR;
  Key.Header.Booth := Ord(PS2MulLostBit);
  Key.Header.Status := S.Status;
  Key.Header.StatusBase := S.StatusBase;
  Key.Header.MAC := S.MAC;
  Key.Header.MACBase := S.MACBase;
  Key.Header.Padding := 0;
  var Values := 0;
  for var I := 0 to Loop.LiveVFSpanCount - 1 do
  begin
    Move(FVF[Loop.LiveVFFirst[I]], Key.Values[Values], Loop.LiveVFLength[I] * 16);
    Inc(Values, Loop.LiveVFLength[I]);
  end;
  for var I := 0 to Loop.ReadCount - 1 do
  begin
    var Quads := Middle * Loop.Reads[I].Count;
    Move((FData + ReadFirst[I] * 16)^, Key.Values[Values], Quads * 16);
    Inc(Values, Quads);
  end;
  var Bytes := SizeOf(Key.Header) + Values * 16;
  var Hash := LoopMemoHash(@Key, Bytes);
  var Index := Integer(Hash and UInt64(Length(Memo.Entries) - 1));
  var Entry: PLoopMemoEntry := @Memo.Entries[Index];
  var Payload: PByte := @Memo.Payload[Index * Memo.Stride];
  var Output := PPS2Reg128(Payload + Memo.KeyBytes);
  var Carried := PPS2Reg128(Payload + Memo.KeyBytes + Memo.OutputBytes);
  var Hit := Entry.Valid and (Entry.Hash = Hash) and (Entry.Trips = Cardinal(Middle))
    and CompareMem(Payload, @Key, Bytes);
  if Hit then
  begin
    var FinalHit: Boolean;
    var Final := FindFinalEntry(Memo, Index, FinalHit);
    ReplayMiddle(Output, Carried, Entry^, not FinalHit);
    if FinalHit then
    begin
      var FinalValues := PPS2Reg128(@Memo.FinalPayload[Index * Memo.FinalStride + Memo.FinalKeyBytes]);
      ReplayFinal(Final, FinalValues, Middle, 1);
      Inc(Cut, Loop.PairCount);
      Run.LoopTailPlan := Loop;
      Run.LoopTailCount := Cut;
    end
    else if Final <> nil then
    begin
      // Publish only at the original final native tail, after its exact
      // state and all ordered stores have retired.
      Run.FinalMemoPlan := Loop;
      Run.FinalMemoIndex := Index;
      Run.FinalTrips := 1;
      Run.FinalStartCount := Cut;
      Run.FinalEndCount := Cut + Loop.PairCount;
      Run.FinalStartCycle := S.Cycles;
      Run.FinalFastBefore := FJitFastPairs;
      for var W := 0 to Loop.WriteSpanCount - 1 do
        Run.FinalWriteFirst[W] := WriteFirst[W] + Middle * Loop.VIDelta[Loop.Writes[W].Reg];
    end;
  end
  else
  begin
    Entry.Valid := False;
    if Length(Memo.FinalEntries) <> 0 then
      Memo.FinalEntries[Index].Valid := False;
    var State: TLoopMemoEntry;
    var Wide := PrepareWideRemaining(Output, Carried, State, @PreparedValues[0], PreparedFinal, Fused);
    if Wide then
    begin
      if Loop.WholeMemorySafe and Loop.WideFinal.Valid and (Memo.WideKernel <> nil) then
        Inc(Memo.WindowWide);
      ReplayMiddle(Output, Carried, State);
    end
    else
    begin
      var StartCycle := S.Cycles;
      var Before := Run.Count;
      var Invalid: Boolean;
      FLoopInside := True;
      try
        Run.Count := ExecuteLoopSlice(Loop, Before, Cut, Run.Limit, Invalid);
      finally
        FLoopInside := False;
      end;
      if Invalid or (Run.Count <> Cut) or (S.TPC <> Loop.HeadPC)
        or (S.Cycles <> StartCycle + Int64(Middle) * Loop.TurnCycles) then
      begin
        // The original work already retired is canonical. Never publish a
        // failed memo, and let the normal chain/stale exit resume that work.
        Run.CarryKnown := 0;
        Run.LoopSeen := False;
        if Invalid then
          Exit(2);
        if (Run.Count <> Before) or (S.Cycles <> StartCycle) or (S.TPC <> Loop.HeadPC) or not S.Running then
          Exit(1);
        Exit;
      end;
    end;
    Move(Key, Payload^, Bytes);
    Entry.Hash := Hash;
    Entry.Trips := Middle;
    if not Wide then
      CaptureLoopStores(Loop, FData, Output, WriteFirst, Middle);
    for var I := 0 to Loop.CarriedCount - 1 do
      Carried[I] := FVF[Loop.Carried[I]];
    Entry.Status := S.Status;
    Entry.StatusBase := S.StatusBase;
    Entry.MAC := S.MAC;
    Entry.MACBase := S.MACBase;
    Entry.CSR := ReadHostMXCSR;
    Entry.Valid := True;
  end;
  Memo.Observe(Hit);
  if Fused then
    RetirePreparedFinal(Cut);
  Run.Count := Cut;
  Run.CarryKnown := 0;
  Run.LoopSeen := False;
  Result := 1;
end;
procedure TPS2VUCore.CompleteFinalMemo(Run: PPS2VURun; Loop: TPS2VUIndependentLoopPlan);
begin
  if Run.FinalMemoPlan <> Loop then
    Exit;
  Run.FinalMemoPlan := nil;
  var Trips := Run.FinalTrips;
  var FinalStart := Run.FinalStartCycle + Int64(Trips - 1) * Loop.TurnCycles;
  if (Loop.Memo = nil) or (Trips < 1) or (Trips > 7) or (Run.Count <> Run.FinalEndCount) or
    (Run.FinalEndCount <> Run.FinalStartCount + Trips * Loop.PairCount) or
    (S.Cycles <> FinalStart + Loop.TurnCycles) or
    (FJitFastPairs - Run.FinalFastBefore <> Trips * Loop.PairCount) or
    (S.TPC <> ((Loop.HeadPC + Cardinal(Loop.PairCount * 8)) and FCodeMask)) or
    (S.BranchTarget <> Loop.HeadPC) or not S.Running or S.BranchPending or S.EndPending or FKickPending or
    (S.FlagQCount <> 0) or (S.ClipQCount <> 0) or (S.QDelay <> 0) or (S.PDelay <> 0) or
    (FJitLazyMAC <> 0) or (FClipVisible <> S.ClipBase) or (FLoadOld > $FFFF) or (FBranchOld > $FFFF) then
    Exit;
  var Memo := TPS2LoopMemo(Loop.Memo);
  var Final: PLoopFinalEntry;
  var Values: PPS2Reg128;
  if Trips = 1 then
  begin
    if Length(Memo.FinalEntries) = 0 then
      Exit;
    Final := @Memo.FinalEntries[Run.FinalMemoIndex];
    Values := PPS2Reg128(@Memo.FinalPayload[Run.FinalMemoIndex * Memo.FinalStride + Memo.FinalKeyBytes]);
  end
  else
  begin
    if Length(Memo.WholeEntries) = 0 then
      Exit;
    Final := @Memo.WholeEntries[Run.FinalMemoIndex].State;
    Values := PPS2Reg128(@Memo.WholePayload[Run.FinalMemoIndex * Memo.WholeStride + Memo.WholeKeyBytes]);
  end;
  for var K := 0 to 3 do
  begin
    var Offset := S.FlagQReady[K] - FinalStart;
    if (Offset < 0) or (Offset > Loop.TurnCycles + 3) then
      Exit;
    Final.FlagReady[K] := Integer(Offset);
    Final.FlagMAC[K] := S.FlagQMAC[K];
    Final.FlagStatus[K] := S.FlagQStatus[K];
  end;
  for var N := 0 to Loop.FinalReadyCount - 1 do
  begin
    var R := Loop.FinalReady[N];
    var Actual: Int64;
    if R.Field = 4 then
      Actual := FReadyAny[R.Reg]
    else
      Actual := FReady[R.Reg, R.Field];
    if Actual <> FinalStart + R.Offset then
      Exit;
  end;
  for var N := 0 to Loop.FinalWrittenCount - 1 do
    Values[Trips * Loop.WriteCount + N] := FVF[Loop.FinalWrittenRegs[N]];
  Final.ACC := S.ACC;
  Final.I := S.I;
  Final.Status := S.Status;
  Final.StatusBase := S.StatusBase;
  Final.MAC := S.MAC;
  Final.MACBase := S.MACBase;
  Final.LoadReg := FLoadReg;
  Final.BranchReg := FBranchReg;
  Final.LoadOffset := Word(Integer(FLoadOld) - Integer(FVI[Loop.FinalLoadSource]));
  Final.BranchOffset := Word(Integer(FBranchOld) - Integer(FVI[Loop.FinalBranchSource]));
  CaptureLoopStores(Loop, FData, Values, Run.FinalWriteFirst, Trips);
  Final.CSR := ReadHostMXCSR;
  Final.Valid := True;
end;

{$ELSE}
procedure TPS2VUCore.CompleteFinalMemo(Run: PPS2VURun; Loop: TPS2VUIndependentLoopPlan);
begin
end;

function TPS2VUCore.TryLoopMemo(Run: PPS2VURun; Loop: TPS2VUIndependentLoopPlan): NativeUInt;
begin
  Result := 0;
end;
{$ENDIF}

// Recognize the exact dependency graph, not the guest PC or register
// names. The two color chains feed both later coordinate groups; the four
// projection/coordinate pairs use the original successive Q versions.
function TPS2VUCore.PlanVertexBatch(const Vertex: TPS2VUVertexStage; out Batch: TPS2VUVertexSources): Boolean;
const
  Outputs: array[0..16] of Byte = (3,4,5,6,7,8,14,15,16,17,18,22,23,24,28,29,30);
  Kinds: array[0..30] of Byte = (5,5,5,5,1,0,0,1,1,5,5,5,5,5,5,1,0,0,0,5,5,5,5,1,0,5,5,5,5,1,0);
  Masks: array[0..30] of Byte = (12,15,15,15,7,7,15,15,15,12,15,2,15,2,15,7,7,1,1,12,15,15,15,7,7,12,15,15,15,7,7);
  Broadcasts: array[0..30] of Byte = (5,4,4,4,4,4,4,4,4,5,4,5,4,5,4,4,4,3,3,5,4,4,4,4,4,5,4,4,4,4,4);

  function A(I: Integer): Integer;
  begin
    Result := Vertex.Terms[I].SourceA div 16;
  end;

  function B(I: Integer): Integer;
  begin
    Result := Vertex.Terms[I].SourceB div 16;
  end;

  function D(I: Integer): Integer;
  begin
    Result := Vertex.Terms[I].Destination div 16;
  end;

  function IsInput(Slot: Integer; Kind: TPS2VUVertexInputKind; Index: Integer): Boolean;
  begin
    Result := (Vertex.Inputs[Slot].Kind = Kind) and (Vertex.Inputs[Slot].Index = Index);
  end;

  function Distinct(const Slots: array of Integer): Boolean;
  begin
    var Used: UInt64 := 0;
    for var Slot in Slots do
    begin
      var Bit := UInt64(1) shl Slot;
      if (Used and Bit) <> 0 then
        Exit(False);
      Used := Used or Bit;
    end;
    Result := True;
  end;

begin
  Result := False;
  Batch := Default(TPS2VUVertexSources);
  if (Vertex.Count <> Length(Kinds)) or (Vertex.OutputCount <> Length(Outputs))
    or not CompareMem(@Vertex.Outputs[0], @Outputs[0], Length(Outputs)) then
    Exit;
  for var I := 0 to High(Kinds) do
  begin
    var T := Vertex.Terms[I];
    if ((T.Operation and 7) <> Kinds[I]) or (T.Mask <> Masks[I]) or (T.Broadcast <> Broadcasts[I]) then
      Exit;
  end;
  for var G := 0 to 3 do
  begin
    var ACCAt: Integer;
    case G of
      0: ACCAt := 1;
      1: ACCAt := 10;
      2: ACCAt := 20;
    else
      ACCAt := 26;
    end;
    var ResultAt := ACCAt + 1;
    if G = 1 then
      Inc(ResultAt);
    if not IsInput(A(ACCAt), viMatrixACC, G) or (D(ACCAt) <> 32)
      or not IsInput(A(ResultAt), viMatrixResult, G) then
      Exit;
  end;
  if not IsInput(A(0), viRegister, 0) or (A(9) <> A(0)) or (A(19) <> A(0)) or (A(25) <> A(0)) then
    Exit;
  if (Vertex.Inputs[A(3)].Kind <> viZeroAdd) or (D(3) <> 32) or (A(14) <> A(3)) or (D(14) <> 32)
    or (A(22) <> A(3)) or (D(22) <> 32) or (A(28) <> A(3)) or (D(28) <> 32) then
    Exit;
  if (A(4) <> D(4)) or (A(15) <> D(15)) or (A(23) <> D(23)) or (A(29) <> D(29))
    or (D(2) <> A(23)) or (D(12) <> A(29)) or (D(21) <> A(4)) or (D(27) <> A(15)) then
    Exit;
  if not IsInput(B(4), viPreviousQ, 0) or not IsInput(B(15), viQuotient, 0)
    or not IsInput(B(23), viQuotient, 1) or not IsInput(B(29), viQuotient, 2)
    or (B(5) <> B(4)) or (B(16) <> B(15)) or (B(24) <> B(23)) or (B(30) <> B(29)) then
    Exit;
  if (A(5) <> D(5)) or (D(0) <> A(5)) or (A(16) <> D(16)) or (D(9) <> A(16))
    or (A(24) <> D(24)) or (D(19) <> A(24)) or (A(30) <> D(30)) or (D(25) <> A(30)) then
    Exit;
  if (D(6) <> 32) or (A(7) <> D(7)) or (A(8) <> D(8)) or (B(7) <> A(6)) or (B(8) <> A(6))
    or (A(17) <> A(18)) or (B(17) <> D(7)) or (B(18) <> D(8)) or (A(11) <> D(7))
    or (A(13) <> D(8)) or (D(11) <> D(17)) or (D(13) <> D(18)) or (A(24) <> D(7)) or (A(30) <> D(17)) then
    Exit;
  // All original guest destinations and independent live sources are
  // distinct, except the explicitly checked dependencies above.
  if not Distinct([A(0), A(3), A(6), B(6), A(7), A(8), A(17), A(5), A(16), A(4), A(15), A(23), A(29), D(17), D(18), 32]) then
    Exit;
  for var Slot in [A(6),B(6),A(7),A(8),A(17),A(5),A(16),A(4),A(15),A(23),A(29),D(17),D(18)] do
    if Vertex.Inputs[Slot].Kind <> viRegister then
      Exit;
  Batch.SharedA := @FVF[Vertex.Inputs[A(6)].Index];
  Batch.SharedB := @FVF[Vertex.Inputs[B(6)].Index];
  Batch.Colors[0] := @FVF[Vertex.Inputs[A(7)].Index];
  Batch.Colors[1] := @FVF[Vertex.Inputs[A(8)].Index];
  Batch.Scale := @FVF[Vertex.Inputs[A(17)].Index];
  Batch.Coordinates[0] := @FVF[Vertex.Inputs[A(5)].Index];
  Batch.Coordinates[1] := @FVF[Vertex.Inputs[A(16)].Index];
  Batch.Projection[0] := @FVF[Vertex.Inputs[A(4)].Index];
  Batch.Projection[1] := @FVF[Vertex.Inputs[A(15)].Index];
  Batch.Add := @FVF[Vertex.Inputs[A(3)].Index];
  Batch.Matrix := @FBlockMap.StagedMadd.Results[0];
  Batch.Quotients := @FBlockMap.StagedQuotients[0];
  Result := True;
end;


{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
procedure TPS2VUCore.PrepareVertexStage(Run: PPS2VURun; Plan: PPS2VUVertexStage);

  procedure Publish;
  begin
    // Certified arithmetic cannot raise U/O. When Z/S are sticky the
    // lazy prefix has no remaining effect, including on the fallback
    // after a wrapped transfer. Give it neutral flag words there too.
    var First := 0;
    if (S.Status and $C0) = $C0 then
      First := Plan.StickyPrefix;
    if First > 0 then
      FillChar(FBlockMap.StagedVertexFlags[0], First * SizeOf(Cardinal), 0);
    if First < Plan.OutputCount then
      PS2VertexFlagWords(@FBlockMap.StagedVertex[First], @FBlockMap.StagedVertexFlags[First],
        (Plan.OutputCount - First + 3) and not 3);
    // The first five feedback bits use only the incoming taps 4..0
    // and 22..18. No generated bit has reached either tap yet.
    FBlockMap.StagedRandom := (S.R shl 5) or ((S.R xor (S.R shr 18)) and 31);
    Run.StagedVertex := @FBlockMap.StagedVertex[0];
  end;

begin
  var CSR := ReadHostMXCSR;
  // Original partial arithmetic may already have raised host precision on
  // an inactive field. The wave may omit it only when the bit is sticky.
  if (CSR and $7FA0) <> $1FA0 then
    Exit;
  if Plan.BatchValid and (FVF[0].Lo = 0) and (FVF[0].Hi = UInt64($3F80000000000000)) then
  begin
    // The first projection consumes the Q that preceded this stage.
    var PreviousQ := S.Q;
    if S.QDelay > 0 then
      PreviousQ := S.PendingQ;
    if PS2VertexBatchRun(@Plan.Batch, @FBlockMap.StagedVertex[0], PreviousQ) then
    begin
      Publish;
      Exit;
    end;
    LoopMemoCSR(CSR);
  end;
  var Scratch: TPS2VUNumericalScratch;
  for var R := 0 to High(Plan.Inputs) do
  begin
    var Input := Plan.Inputs[R];
    case Input.Kind of
      viRegister:
        Scratch[R] := FVF[Input.Index];
      viZeroAdd:
        begin
          // VF0.xyz is positive zero. The PS2 add returns the other
          // operand, except exponent-zero values become positive zero.
          if (FVF[0].UW[0] or FVF[0].UW[1] or FVF[0].UW[2]) <> 0 then
            Exit;
          Scratch[R] := FVF[Input.Index];
          for var K := 0 to 3 do
            if (Scratch[R].UW[K] and $7F800000) = 0 then
              Scratch[R].UW[K] := 0;
        end;
      viAccumulator:
        Scratch[R] := S.ACC;
      viMatrixResult:
        Scratch[R] := FBlockMap.StagedMadd.Results[Input.Index];
      viMatrixACC:
        Scratch[R] := FBlockMap.StagedMadd.Accumulators[Input.Index];
      viPreviousQ, viQuotient:
        begin
          var Q := S.Q;
          if Input.Kind = viQuotient then
            Q := FBlockMap.StagedQuotients[Input.Index]
          else if S.QDelay > 0 then
            Q := S.PendingQ;
          for var K := 0 to 3 do
            Scratch[R].UW[K] := Q;
        end;
    end;
  end;
  Scratch[38] := Default(TPS2Reg128);
  var Flags: TPS2VUWideLoopFlags;
  if not PS2MixedWaveRun(@Scratch[0], Plan.WavePlan, Flags) then
  begin
    LoopMemoCSR(CSR);
    Exit;
  end;
  for var I := 0 to Plan.OutputCount - 1 do
    FBlockMap.StagedVertex[I] := Scratch[Plan.WavePlan.TermOutput[Plan.Outputs[I]]];
  Publish;
end;
{$ENDIF}


function TPS2VUCore.PrepareMixedNumerical(Plan: PPS2VUMixedNumericalRegion): NativeUInt;
begin
  Result := $FFFFFFFF;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if FKickPending or (FMath[vrmMul] <> PS2RegisterMathNativeFor(vrmMul, rmNearest)) then
    Exit;
  var CSR := ReadHostMXCSR;
  if ((CSR and $7F80) <> $1F80) or (Plan.NeedsPrecision and ((CSR and $20) = 0)) then
    Exit;
  var Scratch: TPS2VUNumericalScratch;
  Move(FVF[0], Scratch[0], 32 * SizeOf(TPS2Reg128));
  Scratch[32] := Default(TPS2Reg128);
  for var K := 0 to 3 do
    Scratch[33].UW[K] := S.I;
  for var I := 0 to Plan.ImmediateCount - 1 do
    Scratch[34 + I] := Plan.Immediate[I];
  var Flags: TPS2VUWideLoopFlags;
  var Accepted: Boolean;
  if Length(Plan.WavePlan.Waves) > 0 then
  begin
    Scratch[38] := Default(TPS2Reg128);
    Accepted := PS2MixedWaveRun(@Scratch[0], Plan.WavePlan, Flags);
  end
  else
    Accepted := PS2MixedNumericalRun(@Scratch[0], @Plan.Terms[0], Plan.Count, Flags);
  if not Accepted then
  begin
    LoopMemoCSR(CSR);
    Exit;
  end;
  for var R := 1 to 31 do
    if (Plan.Written and (Cardinal(1) shl R)) <> 0 then
      FVF[R] := Scratch[Plan.WavePlan.Output[R]];
  for var K := 0 to 3 do
    if (Plan.ACCMask and FieldBit(K)) <> 0 then
      S.ACC.UW[K] := Scratch[Plan.WavePlan.Output[32]].UW[K];
  if Plan.ImmediateCount > 0 then
    S.I := Plan.Immediate[Plan.ImmediateCount - 1].UW[0];
  Result := (Flags.ZeroMask and 15) or ((Flags.SignMask and 15) shl 4);
{$ENDIF}
end;


// A scheduled run with no observation inside it. Validate all code and all
// external dependency deadlines before any guest change. Short budgets,
// trace capture, pending branches/ends/kicks and unexpected input latencies
// use the general path. Internal stalls and final ready times are constants.
procedure TPS2VUCore.EmitFast(const Block: TPS2VUCompiledBlock; const Plan: TPS2VUFastPlan; Slow, Stall, Stale, Chain: TJitLabel;
  Region: PPS2VURegionPlan; Loop: TPS2VUIndependentLoopPlan; FastExit: PPS2VUFastExit; Prefix: Boolean; Poll: PPS2VUPair);
type
  TKickSite = record
    Pending, Resume: TJitLabel;
    Issue, CachedBase, KeepCount: Integer;
    StoreOp, Lower: Cardinal;
    Dirty: Cardinal;
    Kept: array[0..15] of ShortInt;
  end;
  PKickSite = ^TKickSite;
var
  J: TJitAsm;
  KickSites: TArray<TKickSite>;
  KickCount: Integer;
  StageFallback: TJitLabel;
  StageFirst: Integer;
  EventReady: array[0..PS2VUBlockPairs - 1] of Integer;
  Slots: array[0..3] of Integer;
  EventCount, PrefixCount, LiveCount, BaseEvent: Integer;
  RangeStarts: array[0..PS2VUBlockPairs - 1] of Cardinal;
  RangeMadds: array[0..PS2VUBlockPairs - 1] of Boolean;
  DynamicMasks: array[0..PS2VUBlockPairs - 1] of Cardinal;
  DynamicInputs: Cardinal;

  function NextPC(PC: Cardinal; Next: Integer): Cardinal;
  begin
    if (Region <> nil) and (Next = Region.Split) then
      Exit(Region.Target);
    Result := (PC + 8) and FCodeMask;
  end;

  function PairAt(PC: Cardinal; I: Integer): PPS2VUPair;
  begin
    if Poll <> nil then
      Exit(Poll + I);
    if Region <> nil then
      Exit(@Region.Decoded[I]);
    Result := @FPairs[PC shr 3];
  end;

  function M(Address: Pointer): TJitOp;
  begin
    Result := JMem(jrSelf, Integer(NativeInt(Address) - NativeInt(Self)));
  end;

  function InputDeadline(Cycle: Integer): TJitOp;
  begin
    case Cycle of
      1:
        Result := JT4;
      2:
        Result := JT5;
    else
      Result := JS1;
    end;
  end;

  function IsClip(Upper: Cardinal): Boolean;
  begin
    Result := ((Upper and $3F) >= $3C) and ((((Upper shr 4) and $7C) or (Upper and 3)) = $1F);
  end;

  // The queue as the general path leaves it after each pair: entries
  // landed by a pair's issue move to the base before it runs; its event
  // (MAC/status, or CLIP) joins the queue after, unless the queue is full.
  procedure Simulate(var Q: TPS2VUQueueSim; Clip: Boolean);
  var
    Ready: array[0..3] of Integer;
  begin
    for var K := 0 to 3 do
    begin
      Q.Slots[K] := K;
      Ready[K] := Q.Off[K];
    end;
    Q.Base := -1;
    Q.Count := Q.Count0;
    var E := 0;
    var PC := Block.PC;
    for var I := 0 to Block.PairCount - 1 do
    begin
      var P := PairAt(PC, I);
      var T := Plan.Issue[I];
      while (Q.Count > 0) and (Ready[0] <= T) do
      begin
        Q.Base := Q.Slots[0];
        for var K := 1 to Q.Count - 1 do
        begin
          Q.Slots[K - 1] := Q.Slots[K];
          Ready[K - 1] := Ready[K];
        end;
        Dec(Q.Count);
      end;
      Q.Visible[I] := Q.Base;
      if (Clip and IsClip(P.Upper)) or (not Clip and P.SetsFlags) then
      begin
        Q.EvReady[E] := T + 4;
        if Q.Count < 4 then
        begin
          Q.Slots[Q.Count] := EventSym + E;
          Ready[Q.Count] := T + 4;
          Inc(Q.Count);
        end;
        Inc(E);
      end;
      // FCSET (after the pair's CLIP): the base is its value (FJitClipSet
      // holds it), the queue empty.
      if Clip and ((P.Upper and $80000000) = 0) and ((P.Lower shr 25) = $11) then
      begin
        Q.Base := ClipSetSym;
        Q.Count := 0;
      end;
      PC := NextPC(PC, I + 1);
    end;
  end;

  // The incoming queue as it is now (the compiler runs as the block is
  // entered), if it is one a run can take (see QueueShape).
  procedure Observed(var Q: TPS2VUQueueSim; Clip: Boolean);
  begin
    Q := Default(TPS2VUQueueSim);
    var Count := S.FlagQCount;
    if Clip then
      Count := S.ClipQCount;
    if (Count < 0) or (Count > 4) then
      Exit;
    Q.Count0 := Count;
    for var K := 0 to Count - 1 do
    begin
      var R := S.FlagQReady[K];
      if Clip then
        R := S.ClipQReady[K];
      Dec(R, S.Cycles);
      if (R < 0) or (R > 3) or ((K > 0) and (R <= Q.Off[K - 1])) then
        Exit;
      Q.Off[K] := Integer(R);
    end;
    Q.Valid := True;
    Simulate(Q, Clip);
  end;

  function SameQueue(const A, B: TPS2VUQueueSim): Boolean;
  begin
    Result := A.Count0 = B.Count0;
    for var K := 0 to A.Count0 - 1 do
      Result := Result and (A.Off[K] = B.Off[K]);
  end;
  // The incoming entries' offsets as bits (see TPS2VUPair.QueueHint), and
  // the queue they make.

  function QueueMask(const Q: TPS2VUQueueSim): Integer;
  begin
    Result := 0;
    for var K := 0 to Q.Count0 - 1 do
      Result := Result or (1 shl Q.Off[K]);
  end;

  procedure FromMask(var Q: TPS2VUQueueSim; Mask: Integer; Clip: Boolean);
  begin
    Q := Default(TPS2VUQueueSim);
    for var O := 0 to 3 do
      if (Mask and (1 shl O)) <> 0 then
      begin
        Q.Off[Q.Count0] := O;
        Inc(Q.Count0);
      end;
    Q.Valid := True;
    Simulate(Q, Clip);
  end;

  // The incoming queue is Q's, else on to Fail.
  procedure CheckQueue(const Q: TPS2VUQueueSim; Clip: Boolean; Fail: TJitLabel);
  begin
    var Count := M(@S.FlagQCount);
    var Ready := M(@S.FlagQReady[0]);
    if Clip then
    begin
      Count := M(@S.ClipQCount);
      Ready := M(@S.ClipQReady[0]);
    end;
    J.Branch(jcNe, jw32, Count, JImm(Q.Count0), Fail);
    for var K := 0 to Q.Count0 - 1 do
    begin
      J.Move(jw64, JT0, JS1);
      J.Alu(jaAdd, jw64, JT0, JImm(Q.Off[K]));
      J.Branch(jcNe, jw64, JMem(jrSelf, Ready.Disp + K * 8), JT0, Fail);
    end;
  end;

  // Where a symbol's MAC, status or clip flag is (see TPS2VUQueueSim).
  function SymbolMAC(Sym: Integer): Integer;
  begin
    if Sym >= EventSym then
      Result := M(@FJitEvents[Sym - EventSym].MAC).Disp
    else if Sym >= 0 then
      Result := M(@S.FlagQMAC[Sym]).Disp
    else
      Result := M(@S.MACBase).Disp;
  end;

  function SymbolStatus(Sym: Integer): Integer;
  begin
    if Sym >= EventSym then
      Result := M(@FJitEvents[Sym - EventSym].Status).Disp
    else if Sym >= 0 then
      Result := M(@S.FlagQStatus[Sym]).Disp
    else
      Result := M(@S.StatusBase).Disp;
  end;

  function SymbolClip(Sym: Integer): Integer;
  begin
    if Sym >= ClipSetSym then
      Result := M(@FJitClipSet).Disp
    else if Sym >= EventSym then
      Result := M(@FJitClipEvents[Sym - EventSym].Value).Disp
    else if Sym >= 0 then
      Result := M(@S.ClipQValue[Sym]).Disp
    else
      Result := M(@S.ClipBase).Disp;
  end;

  procedure Copy32(Dst, Src: Integer);
  begin
    J.Move(jw32, JT0, JMem(jrSelf, Src));
    J.Move(jw32, JMem(jrSelf, Dst), JT0);
  end;

  // All four physical slots are new events. Transpose their MAC/status
  // words without changing the separate architectural arrays or stale slots.
  procedure StoreFlagSlots(const Indices: array of Integer);
  begin
    for var K := 0 to 3 do
      J.VectorLoad(TJitVector(K), M(@FJitEvents[Indices[K]].Ready));
    J.VectorShufflePair(jv0, jv1, $EE);
    J.VectorShufflePair(jv2, jv3, $EE);
    J.VectorShuffle(jv1, jv0, $E4);
    J.VectorShufflePair(jv0, jv2, $88);
    J.VectorShufflePair(jv1, jv2, $DD);
    J.VectorStore(M(@S.FlagQMAC[0]), jv0);
    J.VectorStore(M(@S.FlagQStatus[0]), jv1);
    for var K := 0 to 3 do
    begin
      J.Move(jw64, JT0, JS1);
      J.Alu(jaAdd, jw64, JT0, JImm(EventReady[Indices[K]]));
      J.Move(jw64, M(@S.FlagQReady[K]), JT0);
    end;
  end;

  // A known final topology must match even the unused physical slots.
  // The generic replay already emits Slots/BaseEvent for other inputs.
  function SameFlagTail(const Q: TPS2VUQueueSim): Boolean;
  begin
    Result := (Q.Count = LiveCount) and (Q.Base = EventSym + BaseEvent);
    for var K := 0 to 3 do
      Result := Result and (Q.Slots[K] = EventSym + Slots[K]);
  end;

  // The queue as Q leaves it: the base first, then the slots in order (a
  // slot only takes an entry from one above it, still unwritten).
  procedure Materialize(const Q: TPS2VUQueueSim; Clip: Boolean);
  begin
    if Clip then
    begin
      if Q.Base <> -1 then
        Copy32(M(@S.ClipBase).Disp, SymbolClip(Q.Base));
      for var K := 0 to 3 do
      begin
        var Sym := Q.Slots[K];
        if Sym = K then
          Continue;
        Copy32(M(@S.ClipQValue[K]).Disp, SymbolClip(Sym));
        if Sym >= EventSym then
        begin
          J.Move(jw64, JT0, JS1);
          J.Alu(jaAdd, jw64, JT0, JImm(Q.EvReady[Sym - EventSym]));
        end
        else
          J.Move(jw64, JT0, M(@S.ClipQReady[Sym]));
        J.Move(jw64, M(@S.ClipQReady[K]), JT0);
      end;
      if Q.Count <> Q.Count0 then
        J.Move(jw32, M(@S.ClipQCount), JImm(Q.Count));
      Copy32(M(@FClipVisible).Disp, M(@S.ClipBase).Disp);
      Exit;
    end;
    if Q.Base <> -1 then
    begin
      Copy32(M(@S.MACBase).Disp, SymbolMAC(Q.Base));
      Copy32(M(@S.StatusBase).Disp, SymbolStatus(Q.Base));
    end;
    var Indices: array[0..3] of Integer;
    var AllEvents := True;
    for var K := 0 to 3 do
    begin
      Indices[K] := Q.Slots[K] - EventSym;
      AllEvents := AllEvents and (Indices[K] >= 0);
    end;
    if AllEvents and J.HasVectors and (FIndex = 1) then
      StoreFlagSlots(Indices)
    else
      for var K := 0 to 3 do
      begin
        var Sym := Q.Slots[K];
        if Sym = K then
          Continue;
        Copy32(M(@S.FlagQMAC[K]).Disp, SymbolMAC(Sym));
        Copy32(M(@S.FlagQStatus[K]).Disp, SymbolStatus(Sym));
        if Sym >= EventSym then
        begin
          J.Move(jw64, JT0, JS1);
          J.Alu(jaAdd, jw64, JT0, JImm(Q.EvReady[Sym - EventSym]));
        end
        else
          J.Move(jw64, JT0, M(@S.FlagQReady[Sym]));
        J.Move(jw64, M(@S.FlagQReady[K]), JT0);
      end;
    if Q.Count <> Q.Count0 then
      J.Move(jw32, M(@S.FlagQCount), JImm(Q.Count));
  end;

  // Until a read, a pending Q/P need not be materialized. At the end,
  // account for every elapsed cycle, including scheduled hazard stalls.
  procedure Land(DelayAddress, PendingAddress, ValueAddress: Pointer; Elapsed: Integer; Final: Boolean);
  begin
    var Done := J.NewLabel;
    var Pending := J.NewLabel;
    J.Move(jw32, JT0, M(DelayAddress));
    J.Branch(jcLe, jw32, JT0, JImm(0), Done);
    J.Branch(jcGt, jw32, JT0, JImm(Elapsed), Pending);
    J.Move(jw32, JT1, M(PendingAddress));
    J.Move(jw32, M(ValueAddress), JT1);
    J.Move(jw32, M(DelayAddress), JImm(0));
    J.Jump(Done);
    J.Bind(Pending);
    if Final then
      J.Alu(jaSub, jw32, M(DelayAddress), JImm(Elapsed));
    J.Bind(Done);
  end;

  // An XGKICK in progress takes the quadwords due by the pair issued at
  // Issue (as the general path does before each pair). Only VU stores
  // change what it reads: before each of them and after the last pair.
  procedure KickProgress(Issue: Integer; Lower: Cardinal = 0; CachedBase: Integer = -1; StoreOp: Cardinal = 0);
  begin
    if Region <> nil then
      Exit; // no kick on trace entry or in either span
    // Keep the common no-packet path contiguous. Each cold edge resumes
    // at its own store with exactly the register map at that issue point.
    if KickSites = nil then
      SetLength(KickSites, Block.PairCount + 1);
    var Site: PKickSite := @KickSites[KickCount];
    Inc(KickCount);
    Site.Pending := J.NewLabel;
    Site.Resume := J.NewLabel;
    Site.Issue := Issue;
    Site.CachedBase := CachedBase;
    Site.StoreOp := StoreOp;
    Site.Lower := Lower;
    Site.KeepCount := FKeepCount;
    Site.Dirty := FKeepDirty;
    for var Slot := 0 to FKeepCount - 1 do
      Site.Kept[Slot] := FKeptReg[Slot];
    J.Branch(jcNe, jw8, M(@FKickPending), JImm(0), Site.Pending);
    J.Bind(Site.Resume);
  end;

  procedure EmitPendingKick(const Site: TKickSite);
  begin
    J.Bind(Site.Pending);
    J.Move(jw64, JT0, JS1);
    J.Alu(jaAdd, jw64, JT0, JImm(Site.Issue));
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    if (FIndex = 1) and FVectorMemorySafe and (FDataMask = $3FFF) then
    begin
      if Site.Lower = 0 then
        J.Branch(jcLt, jw64, JT0, M(@FPacketFence), Site.Resume);
      // Compare the SQ/SQI destination to the complete current packet
      // prefix modulo VU1 RAM, including partially written quadwords.
      if ((Site.Lower shr 25) = 1) or ((Site.Lower and $FE0007FF) = $8000037D) then
      begin
        var CheckDue := J.NewLabel;
        J.Branch(jcGe, jw64, JT0, M(@FPacketFence), CheckDue);
        if Site.CachedBase > 0 then
          J.Move(jw32, JT1, JS4)
        else
          J.Move(jw32, JT1, JMem(jrS3, Integer((Site.Lower shr 16) and 15) * 4));
        if (Site.Lower shr 25) = 1 then
          J.Alu(jaAdd, jw32, JT1, JImm(Site.Lower and $3FF));
        J.Alu(jaSub, jw32, JT1, M(@FPacketBase));
        J.Alu(jaAnd, jw32, JT1, JImm($3FF));
        J.Branch(jcAboveEq, jw32, JT1, M(@FKickNextTag), Site.Resume);
        J.Bind(CheckDue);
      end;
    end;
{$ENDIF}
    J.Branch(jcLt, jw64, JT0, M(@FKickDue), Site.Resume);
    J.Move(jw64, M(@S.Cycles), JT0);
    J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).CarryKnown))), JImm(0));
    if Site.CachedBase > 0 then
    begin
      J.Alu(jaAnd, jw32, JS4, JImm($FFFF));
      J.Move(jw32, JMem(jrS3, Site.CachedBase * 4), JS4);
    end;
    // The no-call edge retains exactly the same compile-time cache map.
    // Publish the dirty values only on the actual observation edge; reload
    // its kept values without altering the metadata of the common join.
    if Site.Dirty <> 0 then
      for var Slot := 0 to Site.KeepCount - 1 do
        if (Site.Dirty and (Cardinal(1) shl Slot)) <> 0 then
          J.VectorStoreKept(VFOperand(Site.Kept[Slot]), Slot);
    J.Call(@TPS2VUCore.TakeKick, [JSelf, JImm(0)]);
    if (Site.Dirty <> 0) or (Site.KeepCount > J.VectorStableKeepCount) then
      for var Slot := Ord(FBlockMap.PinZero) to Site.KeepCount - 1 do
        if Site.Kept[Slot] >= 0 then
        begin
          J.VectorLoad(jv3, VFOperand(Site.Kept[Slot]));
          J.VectorKeep(Slot, jv3);
        end;
    EmitFrameZero;
    if Site.CachedBase > 0 then
      J.Move(jw32, JS4, JMem(jrS3, Site.CachedBase * 4));
    if Site.StoreOp <> 0 then
    begin
      // TakeKick clobbers T3 and a callback can change the base. Use
      // the live VI and mark the resulting quad again on this edge.
      J.Move(jw32, JT3, JMem(jrS3, Integer((Site.StoreOp shr 11) and 15) * 4));
      J.Alu(jaAdd, jw32, JT3, JImm(Site.StoreOp and $3FF));
      EmitDataAddress(jrT3, JS2);
    end;
    J.Jump(Site.Resume);
  end;

  procedure QueueShape(CountAddress, ReadyAddress: Pointer);
  begin
    var Done := J.NewLabel;
    J.Move(jw32, JT0, M(CountAddress));
    J.Branch(jcAbove, jw32, JT0, JImm(4), Slow);
    J.Branch(jcEq, jw32, JT0, JImm(0), Done);
    J.Move(jw64, JT2, JS1);
    J.Alu(jaAdd, jw64, JT2, JImm(3));
    for var K := 0 to 3 do
    begin
      var Last := J.NewLabel;
      J.Move(jw64, JT1, JMem(jrSelf, M(ReadyAddress).Disp + K * 8));
      if K > 0 then
        J.Branch(jcLe, jw64, JT1, JMem(jrSelf, M(ReadyAddress).Disp + (K - 1) * 8), Slow);
      J.Branch(jcNe, jw32, JT0, JImm(K + 1), Last);
      J.Branch(jcGt, jw64, JT1, JT2, Slow);
      J.Jump(Done);
      J.Bind(Last);
    end;
    J.Bind(Done);
  end;

  // A run's event a queue symbol stands for (see TPS2VUQueueSim) is read.
  procedure NeedSymbol(var Needed: array of Boolean; Sym: Integer);
  begin
    if (Sym >= EventSym) and (Sym < EventSym + Length(Needed)) then
      Needed[Sym - EventSym] := True;
  end;

  procedure NeedQueue(var Needed: array of Boolean; const Q: TPS2VUQueueSim);
  begin
    if not Q.Valid then
      Exit;
    NeedSymbol(Needed, Q.Base);
    for var K := 0 to 3 do
      NeedSymbol(Needed, Q.Slots[K]);
  end;

  // Once three cycles have elapsed all incoming events have landed. The
  // remaining queue evolution is entirely compile-time: symbols identify
  // captured MAC/status values, -1 leaves that physical tail slot untouched.
  procedure DrainSymbols(Cycle: Integer);
  begin
    while (LiveCount > 0) and (EventReady[Slots[0]] <= Cycle) do
    begin
      BaseEvent := Slots[0];
      for var K := 1 to LiveCount - 1 do
        Slots[K - 1] := Slots[K];
      Dec(LiveCount);
    end;
  end;

  // The run's pairs and its end, for incoming queues FlagQ and ClipQ: known
  // on entry (Fixed: checked there), else checked at the end.
  // The queue Q (simulated through the run) leaves, as offsets from the
  // next run's start (the run ends after LastCycle) equal to the ones it
  // was simulated from.
  function LeavesAsFound(const Q: TPS2VUQueueSim; LastCycle: Integer): Boolean;
  begin
    Result := Q.Valid and (Q.Count = Q.Count0);
    for var K := 0 to Q.Count - 1 do
    begin
      if not Result then
        Exit;
      var Sym := Q.Slots[K];
      Result := (Sym >= EventSym) and (Sym < ClipSetSym) and (Q.EvReady[Sym - EventSym] - (LastCycle + 1) = Q.Off[K]);
    end;
  end;

  procedure StoreReady(const Schedule: TPS2VUFastPlan; LastCycle, Offset: Integer);
  begin
    var Pending := Max(LastCycle - 3, -1);
    // VU0 can return to the EE at a prefix cut. SaveRun includes retired lanes.
    if FIndex = 0 then
      Pending := -1;
    for var R := 1 to 31 do
      if Schedule.WriteAny[R] > Pending then
      begin
        J.Move(jw64, JT0, JS1);
        J.Alu(jaAdd, jw64, JT0, JImm(Schedule.WriteAny[R] + Offset + 4));
        J.Move(jw64, M(@FReadyAny[R]), JT0);
        for var K := 0 to 3 do
          if Schedule.WriteAt[R, K] = Schedule.WriteAny[R] then
            J.Move(jw64, M(@FReady[R, K]), JT0);
        for var K := 0 to 3 do
          if (Schedule.WriteAt[R, K] > Pending) and (Schedule.WriteAt[R, K] <> Schedule.WriteAny[R]) then
          begin
            J.Move(jw64, JT0, JS1);
            J.Alu(jaAdd, jw64, JT0, JImm(Schedule.WriteAt[R, K] + Offset + 4));
            J.Move(jw64, M(@FReady[R, K]), JT0);
          end;
      end;
  end;

  // A certificate is made at the first MADD of a straight sequence. Only
  // upper arithmetic with a lower NOP is admitted, and no certified input
  // can have been written since the certificate (both halves read old VF).
  function RangeKind(const P: TPS2VUPair): Integer;
  begin
    Result := 0;
    if (P.Lower <> $8000033C) or (P.Upper shr 25 <> 0) or ((P.Upper shr 21) and 15 = 0) then
      Exit;
    var F := P.Upper and $3F;
    if F >= $3C then
      F := ((P.Upper shr 4) and $7C) or (P.Upper and 3);
    if F in [$08..$0B, $29] then
      Result := 1
    else if F in [$18..$1B, $2A] then
      Result := 2;
  end;

  procedure PlanMaddRanges;
  begin
    FillChar(RangeStarts, SizeOf(RangeStarts), 0);
    FillChar(RangeMadds, SizeOf(RangeMadds), 0);
    if (Region <> nil) or (FIndex <> 1) or not FVectorMemorySafe or not J.HasVectors or not PS2VectorAVX512 then
      Exit;
    var I := 0;
    while I < Block.PairCount do
    begin
      var P := PairAt((Block.PC + Cardinal(I) * 8) and FCodeMask, I);
      if RangeKind(P^) <> 1 then
      begin
        Inc(I);
        Continue;
      end;
      var First := I;
      var Inputs: Cardinal := 0;
      var Written: Cardinal := 0;
      var MaddCount := 0;
      while I < Block.PairCount do
      begin
        P := PairAt((Block.PC + Cardinal(I) * 8) and FCodeMask, I);
        var Kind := RangeKind(P^);
        if Kind = 0 then
          Break;
        if Kind = 1 then
        begin
          var Sources := (Cardinal(1) shl ((P.Upper shr 11) and 31)) or (Cardinal(1) shl ((P.Upper shr 16) and 31));
          if (Sources and Written) <> 0 then
            Break;
          Inputs := Inputs or Sources;
          Inc(MaddCount);
        end;
        if (P.U.Dest > 0) and (P.U.Dest <= 31) and (P.U.DestMask <> 0) then
          Written := Written or (Cardinal(1) shl P.U.Dest);
        Inc(I);
      end;
      // Amortize one range scan over a long sequence of arithmetic calls.
      if MaddCount >= 8 then
      begin
        var Count := 0;
        for var R := 0 to 31 do
          if (Inputs and (Cardinal(1) shl R)) <> 0 then
            Inc(Count);
        if MaddCount >= Count then
        begin
          RangeStarts[First] := Inputs;
          for var K := First to I - 1 do
            RangeMadds[K] := RangeKind(PairAt((Block.PC + Cardinal(K) * 8) and FCodeMask, K)^) = 1;
        end;
      end;
    end;
  end;

  procedure PlanDynamicRanges;
  begin
    FillChar(DynamicMasks, SizeOf(DynamicMasks), 0);
    DynamicInputs := 0;
    if (Region <> nil) or (FIndex <> 1) or not FVectorMemorySafe or not J.HasVectors or not PS2VectorAVX512 then
      Exit;
    for var I := 0 to Block.PairCount - 1 do
    begin
      var P := PairAt((Block.PC + Cardinal(I) * 8) and FCodeMask, I);
      if RangeMadds[I] or (P.Upper shr 25 <> 0) or (((P.Upper shr 21) and 15) = 0) then
        Continue;
      var Fn := P.Upper and $3F;
      if Fn >= $3C then
        Fn := ((P.Upper shr 4) and $7C) or (P.Upper and 3);
      if Fn in [$08..$0B, $29] then
      begin
        DynamicMasks[I] := (Cardinal(1) shl ((P.Upper shr 11) and 31)) or (Cardinal(1) shl ((P.Upper shr 16) and 31));
        DynamicInputs := DynamicInputs or DynamicMasks[I];
      end;
    end;
  end;

  function WrittenVF(const P: TPS2VUPair): Cardinal;
  begin
    Result := 0;
    if (P.U.Dest > 0) and (P.U.Dest <= 31) and (P.U.DestMask <> 0) then
      Result := Cardinal(1) shl P.U.Dest;
    if (P.L.Dest > 0) and (P.L.Dest <= 31) and (P.L.DestMask <> 0) then
      Result := Result or (Cardinal(1) shl P.L.Dest);
    // RNEXT and RGET write VF without a delayed pipeline destination.
    // Even a single changed field invalidates a whole-vector range check.
    if ((P.Upper and $80000000) = 0) and ((P.Lower and $800007FE) = $8000043C)
      and ((P.Lower and $01E00000) <> 0) then
    begin
      var R := (P.Lower shr 16) and 31;
      if R <> 0 then
        Result := Result or (Cardinal(1) shl R);
    end;
  end;

  // Look for independent broadcast chains separated by other original
  // pairs. The intermediate MAC events must be lazy; the terminal result
  // can reconstruct its original visible MAC/status event.
  function PlanStagedMadd(First, EventFirst: Integer; const Needed: array of Boolean; out Parallel: TPS2VUParallelMaddRegion;
    out Inputs: Cardinal; out Past: Integer; var Kinds: array of TPS2VUStagedMaddKind; var GroupAt, QuotientAt: array of Byte;
    out Quotients: UInt64): Boolean;
  var
    Mixed: TPS2VUMaddRegion;
    Terms: array[0..23] of TPS2VUMaddTerm;
    Starts: array[0..3] of Integer;

    function OriginalPair(I: Integer): PPS2VUPair;
    begin
      Result := PairAt((Block.PC + Cardinal(I) * 8) and FCodeMask, I);
    end;

    // A chain may cross RNEXT/RGET: CheckSpan also checks their VF
    // writes. DIV only changes I/D and their sticky bits, so a seed's
    // deferred Z/S can still be merged at the terminal MADD.
    function LowerAllowed(const P: TPS2VUPair; Gap: Boolean): Boolean;
    begin
      if (P.Upper and $80000000) <> 0 then
        Exit(Gap);
      var Lower := P.Lower;
      if Lower = $8000033C then
        Exit(True);
      if (Lower shr 25) in [$00, $01, $04, $05, $08, $09] then
        Exit(True);
      if Lower shr 25 <> $40 then
        Exit(False);
      if (Lower and $3F) < $3C then
        Exit((Lower and $3F) in [$30, $31, $32, $34, $35]);
      var Index := ((Lower shr 4) and $7C) or (Lower and 3);
      Result := (Index in [$30, $31, $34..$37, $3C..$3F])
        or (Gap and (Index in [$38..$3B, $40..$43]));
    end;

    function ReadChain(At: Integer): Integer;
    begin
      Result := 0;
      var Count := 0;
      for var I := At to Min(At + High(Terms), Block.PairCount - 1) do
      begin
        var P := OriginalPair(I);
        var U := P.Upper;
        if (U shr 25 <> 0) or (((U shr 21) and 15) <> 15) or not P.SetsFlags then
          Exit;
        if not LowerAllowed(P^, False) and ((P.Lower and $FE0007FE) <> $8000043C)
          and not ((Count = 0) and ((P.Lower and $FE0007FF) = $800003BC)) then
          Exit;
        var Fn := U and $3F;
        var Acc := Fn >= $3C;
        if Acc then
          Fn := ((U shr 4) and $7C) or (U and 3);
        var Operation: Cardinal;
        if Count = 0 then
        begin
          if not Acc or not (Fn in [$18..$1B]) then
            Exit;
          Operation := 0;
        end
        else
        begin
          if not (Fn in [$08..$0B]) then
            Exit;
          Operation := 2 - Ord(Acc);
        end;
        Terms[Count].Operation := Operation;
        Terms[Count].SourceA := ((U shr 11) and 31) * 16;
        Terms[Count].SourceB := ((U shr 16) and 31) * 16 + (U and 3) * 4;
        Terms[Count].Destination := ((U shr 6) and 31) * 16;
        Inc(Count);
        if Operation = 2 then
        begin
          if Count >= 3 then
            Result := Count;
          Exit;
        end;
      end;
    end;

    function CheckSpan(Count, Groups: Integer): Boolean;
    begin
      Result := False;
      var FlagAt := EventFirst;
      for var I := First to Past - 1 do
      begin
        var P := OriginalPair(I);
        if ((P.Upper and $7E000000) <> 0) or not LowerAllowed(P^, True) then
          Exit;
        if (WrittenVF(P^) and Inputs) <> 0 then
          Exit;
        if P.SetsFlags then
        begin
          if Needed[FlagAt] then
            for var G := 0 to Groups - 1 do
              if (I >= Starts[G]) and (I < Starts[G] + Count - 1) then
                Exit;
          Inc(FlagAt);
        end;
      end;
      Result := True;
    end;

    // Independent full MULA/MADDbc chains may share both vector
    // coefficients. The lower integer work still issues in order.
    function PlanVectorPairs: Boolean;
    begin
      Result := False;
      if First + 6 > Block.PairCount then
        Exit;
      var Groups := 0;
      Inputs := 0;
      Parallel := Default(TPS2VUParallelMaddRegion);
      while (Groups < 4) and (First + 2 * Groups + 1 < Block.PairCount) do
      begin
        var At := First + 2 * Groups;
        var A := OriginalPair(At);
        var B := OriginalPair(At + 1);
        if ((A.Upper and $FFE007FF) <> $01E002BE) or ((B.Upper and $FFE0003C) <> $01E00008)
          or not A.SetsFlags or not B.SetsFlags or (((A.Upper xor B.Upper) and $1F0000) <> 0)
          or ((A.Lower <> $8000033C) and (DecodeIntegerLower(A.Lower).Dest < 0))
          or ((B.Lower <> $8000033C) and (DecodeIntegerLower(B.Lower).Dest < 0)) then
          Break;
        var Mul := (A.Upper shr 11) and 31;
        var Add := (B.Upper shr 11) and 31;
        var Weight := (A.Upper shr 16) and 31;
        if Groups = 0 then
        begin
          Parallel.Terms[0].SourceA := Mul * 16;
          Parallel.Terms[1].SourceA := Add * 16;
          Inputs := (Cardinal(1) shl Mul) or (Cardinal(1) shl Add);
        end
        else if (Parallel.Terms[0].SourceA <> Mul * 16) or (Parallel.Terms[1].SourceA <> Add * 16) then
          Break;
        Starts[Groups] := At;
        Inputs := Inputs or (Cardinal(1) shl Weight);
        Parallel.Terms[0].Lanes[Groups] := Weight * 16;
        for var K := 0 to 3 do
          Parallel.Terms[1].Lanes[Groups * 4 + K] := Cardinal(Groups * 4) + (B.Upper and 3);
        Inc(Groups);
      end;
      if Groups < 3 then
        Exit;
      Past := First + 2 * Groups;
      if not CheckSpan(2, Groups) then
        Exit;
      if Groups = 3 then
      begin
        // Duplicate group zero in the unused fourth vector.
        Parallel.Terms[0].Lanes[3] := Parallel.Terms[0].Lanes[0];
        for var K := 12 to 15 do
          Parallel.Terms[1].Lanes[K] := Parallel.Terms[1].Lanes[0];
      end;
      Parallel.Count := 2;
      Parallel.Groups := Groups;
      Parallel.FirstRemaining := 2;
      Parallel.VectorPair := True;
      Parallel.DirectInputs := Inputs;
      for var G := 0 to Groups - 1 do
      begin
        var At := Starts[G];
        Kinds[At] := smIntermediate;
        Kinds[At + 1] := smResult;
        GroupAt[At] := G;
        GroupAt[At + 1] := G;
      end;
      // Earlier ACCs are overwritten before any non-staged instruction.
      Kinds[Past - 2] := smAccumulator;
      Result := True;
    end;

    // Track each field back to its value at the staging entry or to the
    // result of an earlier original chain. A lower DIV reads before either
    // half commits. Unknown fields never enter the batch.
    procedure PlanQuotients;
    var
      Fields: array[0..31, 0..3] of Byte;
      Divisions: array[0..3] of Integer;
      Sources: array[0..3] of Byte;

      procedure Invalidate(Reg: Integer; Mask: Cardinal);
      begin
        if (Reg <= 0) or (Reg > 31) then
          Exit;
        for var K := 0 to 3 do
          if (Mask and FieldBit(K)) <> 0 then
            Fields[Reg, K] := $FF;
      end;

    begin
      for var R := 0 to 31 do
        for var K := 0 to 3 do
          Fields[R, K] := R * 4 + K;
      var Numerator := -1;
      var Count := 0;
      for var I := First to Block.PairCount - 1 do
      begin
        var P := OriginalPair(I);
        if ((P.Upper and $7E000000) <> 0) or not LowerAllowed(P^, True) then
          Break;
        var Lower := -1;
        if ((P.Upper and $80000000) = 0) and ((P.Lower and $FE00003C) = $8000003C) then
          Lower := ((P.Lower shr 4) and $7C) or (P.Lower and 3);
        if Lower = $38 then
        begin
          var A := Fields[(P.Lower shr 11) and 31, (P.Lower shr 21) and 3];
          var B := Fields[(P.Lower shr 16) and 31, (P.Lower shr 23) and 3];
          if (A < 128) and (B < 144) and ((Numerator < 0) or (Numerator = A)) then
          begin
            Numerator := A;
            Divisions[Count] := I;
            Sources[Count] := B;
            Inc(Count);
            if Count = Length(Divisions) then
              Break;
          end;
        end;
        Invalidate(P.L.Dest, P.L.DestMask);
        if Lower in [$40, $41] then
          Invalidate((P.Lower shr 16) and 31, (P.Lower shr 21) and 15);
        Invalidate(P.U.Dest, P.U.DestMask);
        if (Kinds[I] = smResult) and (P.U.Dest > 0) and (P.U.Dest <= 31) then
          for var K := 0 to 3 do
            Fields[P.U.Dest, K] := 128 + GroupAt[I] * 4 + K;
      end;
      if Count < 3 then
        Exit;
      // Duplicate an admitted divisor for unused SIMD lanes. No additional
      // host status bits can be raised by repeating the same calculation.
      for var G := Count to High(Sources) do
        Sources[G] := Sources[0];
      Quotients := (UInt64(Count) shl 40) or (UInt64(Numerator) shl 32);
      for var G := 0 to High(Sources) do
        Quotients := Quotients or (UInt64(Sources[G]) shl (G * 8));
      for var G := 0 to Count - 1 do
        QuotientAt[Divisions[G]] := G + 1;
      Past := Max(Past, Divisions[Count - 1] + 1);
    end;
  begin
    Result := False;
    Quotients := 0;
    if (OriginalPair(First).Upper and $FFE007FF) = $01E002BE then
      Exit(PlanVectorPairs);
    var Count := ReadChain(First);
    if (Count < 3) or (Count > 8) then
      Exit;
    Mixed := Default(TPS2VUMaddRegion);
    Move(Terms[0], Mixed.Terms[0], Count * SizeOf(TPS2VUMaddTerm));
    Starts[0] := First;
    var Groups := 1;
    var Next := First + Count;
    while (Next < Block.PairCount) and (Groups < Length(Starts)) do
    begin
      var TermsCount := ReadChain(Next);
      var Matches := TermsCount = Count;
      if Matches then
        for var T := 0 to Count - 1 do
          if Terms[T].SourceA <> Mixed.Terms[T].SourceA then
          begin
            Matches := False;
            Break;
          end;
      if Matches then
      begin
        Starts[Groups] := Next;
        Move(Terms[0], Mixed.Terms[Groups * Count], Count * SizeOf(TPS2VUMaddTerm));
        Inc(Groups);
        Inc(Next, Count);
      end
      else
        Inc(Next);
    end;
    // A later entry can have just two complete columns left. The
    // planner fills inactive lanes with group zero, never extra inputs.
    while (Groups >= 3) or ((Groups = 2) and (Count = 4) and (First > 0)) do
    begin
      Past := Starts[Groups - 1] + Count;
      Mixed.Count := Groups * Count;
      Inputs := 0;
      for var T := 0 to Mixed.Count - 1 do
        Inputs := Inputs or (Cardinal(1) shl (Mixed.Terms[T].SourceA div 16)) or (Cardinal(1) shl (Mixed.Terms[T].SourceB div 16));
      // Adjacent chains continue to use the original compound kernel.
      if (Past > First + Mixed.Count) and CheckSpan(Count, Groups)
        and PS2PlanParallelMadd(Mixed, Parallel) and (Parallel.Groups = Groups) and (Parallel.Count = Count) then
      begin
        for var G := 0 to Groups - 1 do
          for var T := 0 to Count - 1 do
          begin
            var I := Starts[G] + T;
            Kinds[I] := smIntermediate;
            if T = Count - 2 then
              Kinds[I] := smAccumulator
            else if T = Count - 1 then
              Kinds[I] := smResult;
            GroupAt[I] := G;
          end;
        PlanQuotients;
        Exit(True);
      end;
      Dec(Groups);
    end;
  end;

  // Use a single numerical descriptor for long mixed arithmetic, while the
  // original scheduled body still supplies all issue times and flag queues.
  // Extend an already certified matrix/quotient stage with independent
  // numerical uses of those results. Unknown lower-written fields never
  // become inputs; original lower instructions and Q issue still retire.
  function PlanVertexStage(First: Integer; var Past: Integer; var Kinds: array of TPS2VUStagedMaddKind;
    var GroupAt: array of Byte; const QuotientAt: array of Byte; out Vertex: TPS2VUVertexStage): Boolean;
  var
    Known, Initial: array[0..32] of Cardinal;
    Selected: array[0..PS2VUBlockPairs - 1] of Integer;
    Failed: Boolean;

    function Slot(Kind: TPS2VUVertexInputKind; Index: Integer): Integer;
    begin
      if Kind = viAccumulator then
        Result := 32
      else
      begin
        for var R := 0 to High(Vertex.Inputs) do
          if (Vertex.Inputs[R].Kind = Kind) and (Vertex.Inputs[R].Index = Index) then
            Exit(R);
        Result := -1;
        for var R := 0 to High(Vertex.Inputs) do
          if (R <> 32) and (Vertex.Inputs[R].Kind = viUnused) then
          begin
            Result := R;
            Break;
          end;
        if Result < 0 then
        begin
          Failed := True;
          Exit(0);
        end;
      end;
      Vertex.Inputs[Result].Kind := Kind;
      Vertex.Inputs[Result].Index := Index;
    end;

    function VFSlot(Reg: Integer): Integer;
    begin
      if Reg = 32 then
        Result := Slot(viAccumulator, 0)
      else
        Result := Slot(viRegister, Reg);
    end;

    function AddTerm(A, B, Dest: Integer; Operation, Broadcast, Mask: Cardinal): Integer;
    begin
      Result := Vertex.Count;
      if Failed or (Vertex.Count = Length(Vertex.Terms)) then
      begin
        Failed := True;
        Exit(0);
      end;
      var T: PPS2VUWideLoopTerm := @Vertex.Terms[Vertex.Count];
      T.SourceA := A * 16;
      T.SourceB := B * 16;
      T.Destination := Dest * 16;
      T.Operation := Operation;
      T.Broadcast := Broadcast;
      T.Mask := Mask;
      Inc(Vertex.Count);
    end;

  begin
    Result := False;
    Vertex := Default(TPS2VUVertexStage);
    Failed := False;
    for var R := 0 to High(Known) do
    begin
      Known[R] := 15;
      Initial[R] := 15;
    end;
    for var I := 0 to High(Selected) do
      Selected[I] := -1;
    var PreviousQ := -1;
    var PendingQ := -1;
    var DivIssue := -1;
    var Last := First;
    for var I := First to Block.PairCount - 1 do
    begin
      var P := PairAt((Block.PC + Cardinal(I) * 8) and FCodeMask, I);
      if (P.Upper and $FE000000) <> 0 then
        Break;
      var Lower := P.Lower;
      var LowerSpecial := -1;
      if (Lower and $FE00003C) = $8000003C then
        LowerSpecial := ((Lower shr 4) and $7C) or (Lower and 3);
      var LowerMask: Cardinal := 0;
      var LowerSource := Integer((Lower shr 11) and 31);
      var LowerDest := Integer((Lower shr 16) and 31);
      if ((Lower shr 25) = $00) or (LowerSpecial in [$30, $31, $34, $36, $3D, $40, $41]) then
        LowerMask := VectorLaneMask((Lower shr 21) and 15)
      else if not ((Lower = $8000033C) or ((Lower shr 25) in [$01, $04, $05, $08, $09])
        or (LowerSpecial in [$35, $37, $38, $3C, $3E, $3F])) then
        Break;
      if LowerSpecial = $38 then
      begin
        if QuotientAt[I] = 0 then
          Break;
        if PendingQ < 0 then
          PreviousQ := Slot(viPreviousQ, 0)
        else
          PreviousQ := PendingQ;
        PendingQ := Slot(viQuotient, QuotientAt[I] - 1);
        DivIssue := Plan.Issue[I];
      end;
      var U := P.Upper;
      var F := U and $3F;
      var ACC := F >= $3C;
      var Dest := Integer((U shr 6) and 31);
      if ACC then
      begin
        F := ((U shr 4) and $7C) or (U and 3);
        Dest := 32;
      end;
      var HasMath := not (ACC and (F = $2F));
      if HasMath then
      begin
        // Lower reads see the old upper value, before either half commits.
        // A same-pair destination collision needs a different SSA version.
        if (LowerDest > 0) and (LowerMask <> 0) and ((LowerDest = Dest)
          or ((LowerSpecial in [$30, $31]) and (LowerSource = Dest))) then
          Break;
        var Mask := VectorLaneMask((U shr 21) and 15);
        if (Mask = 0) or not P.SetsFlags then
          Break;
        case Kinds[I] of
          smIntermediate:
            Known[Dest] := Known[Dest] and not Mask;
          smAccumulator, smResult:
            begin
              var Kind := viMatrixResult;
              if Kinds[I] = smAccumulator then
                Kind := viMatrixACC;
              var Source := Slot(Kind, GroupAt[I]);
              AddTerm(Source, Source, VFSlot(Dest), 5, 4, 15);
              Known[Dest] := 15;
            end;
          smNone:
            begin
              var Operation: Cardinal;
              if F in [$18..$1C, $2A] then
                Operation := 0
              else if F in [$08..$0B, $21, $29] then
                Operation := 1
              else if F = $28 then
                Operation := 7
              else
                Break;
              var A := Integer((U shr 11) and 31);
              var B := Integer((U shr 16) and 31);
              var Broadcast: Cardinal := 4;
              if F <= $1B then
                Broadcast := U and 3;
              var BKnown := Known[B];
              var ZeroAdd := (Operation = 7) and (A = 0) and ((Mask and 8) = 0)
                and ((Initial[B] and Mask) = Mask);
              var BSlot: Integer;
              if F in [$1C, $21] then
              begin
                if (DivIssue < 0) or (LowerSpecial = $38) then
                  Break;
                if Plan.Issue[I] - DivIssue >= 7 then
                  BSlot := PendingQ
                else
                  BSlot := PreviousQ;
                BKnown := 15;
              end
              else if ZeroAdd then
                BSlot := Slot(viZeroAdd, B)
              else
                BSlot := VFSlot(B);
              var NeedB := Mask;
              if Broadcast < 4 then
                NeedB := Cardinal(1) shl Broadcast;
              if (Dest <> 0) and ((Known[A] and Mask) = Mask) and ((BKnown and NeedB) = NeedB)
                and ((Operation <> 1) or ((Known[32] and Mask) = Mask)) then
              begin
                if ZeroAdd then
                begin
                  // The original commit still uses Mask. Inactive private
                  // fields are now unknown and cannot feed another term.
                  Vertex.Outputs[Vertex.OutputCount] := AddTerm(BSlot, BSlot, VFSlot(Dest), 5, 4, 15);
                  Known[Dest] := Mask;
                end
                else
                begin
                  Vertex.Outputs[Vertex.OutputCount] := AddTerm(VFSlot(A), BSlot, VFSlot(Dest), Operation, Broadcast, Mask);
                  Known[Dest] := Known[Dest] or Mask;
                end;
                Selected[I] := Vertex.OutputCount;
                Inc(Vertex.OutputCount);
                Last := I + 1;
              end
              else if Dest <> 0 then
                Known[Dest] := Known[Dest] and not Mask;
            end;
        else
          Break;
        end;
        if Dest <> 0 then
          Initial[Dest] := Initial[Dest] and not Mask;
      end;
      if (LowerDest > 0) and (LowerMask <> 0) then
      begin
        if LowerSpecial in [$30, $31] then
        begin
          var ValueMask := Known[LowerSource];
          var Shuffle := 4;
          if LowerSpecial = $31 then
          begin
            ValueMask := (ValueMask shr 1) or ((ValueMask and 1) shl 3);
            Shuffle := 5;
          end;
          if (ValueMask and LowerMask) <> 0 then
          begin
            var Source := VFSlot(LowerSource);
            AddTerm(Source, Source, VFSlot(LowerDest), 5, Shuffle, LowerMask);
          end;
          Known[LowerDest] := (Known[LowerDest] and not LowerMask) or (ValueMask and LowerMask);
        end
        else
          Known[LowerDest] := Known[LowerDest] and not LowerMask;
        Initial[LowerDest] := Initial[LowerDest] and not LowerMask;
      end;
      if Failed then
        Exit;
    end;
    if Failed or (Vertex.OutputCount < 8) then
      Exit;
    // Every selected upper still retires through its real masked commit.
    // Only private source reads can require the inactive old destination.
    var Live: array[0..37] of Cardinal;
    FillChar(Live, SizeOf(Live), 0);
    for var I := Vertex.Count - 1 downto 0 do
    begin
      var T: PPS2VUWideLoopTerm := @Vertex.Terms[I];
      var Dest := T.Destination div 16;
      var Preserved := Live[Dest] and not T.Mask;
      if (T.Mask <> 15) and (Preserved = 0) then
        T.Operation := T.Operation or PS2VUNumericalDiscardInactive;
      Live[Dest] := Preserved;
      var Kind := T.Operation and 7;
      var NeedA := T.Mask;
      if (Kind = 5) and (T.Broadcast = 5) then
        NeedA := ((NeedA shl 1) and 15) or (NeedA shr 3);
      Live[T.SourceA div 16] := Live[T.SourceA div 16] or NeedA;
      if Kind <> 5 then
      begin
        var NeedB := T.Mask;
        if T.Broadcast < 4 then
          NeedB := Cardinal(1) shl T.Broadcast;
        Live[T.SourceB div 16] := Live[T.SourceB div 16] or NeedB;
        if Kind = 1 then
          Live[32] := Live[32] or T.Mask;
      end;
    end;
    CertifyNumericalTerms(Slice(Vertex.Terms, Vertex.Count), 16, 1);
    if not PS2PlanMixedWaves(Slice(Vertex.Terms, Vertex.Count), Vertex.WavePlan)
      or (Length(Vertex.WavePlan.Waves) + 3 > Vertex.OutputCount) then
      Exit;
    for var I := First to Last - 1 do
      if Selected[I] >= 0 then
      begin
        Kinds[I] := smNumerical;
        GroupAt[I] := Selected[I];
      end;
    Vertex.BatchValid := PlanVertexBatch(Vertex, Vertex.Batch);
    Past := Max(Past, Last);
    Result := True;
  end;


  function PlanMixedNumerical(First, EventFirst: Integer; const Needed: array of Boolean;
    out Numerical: TPS2VUMixedNumericalRegion): Boolean;
  begin
    Numerical := Default(TPS2VUMixedNumericalRegion);
    Result := False;
    var OtherTerms := 0;
    var Event := EventFirst;
    var ACCWritten: Cardinal := 0;
    var ImmediateReg := 33;
    for var I := First to Block.PairCount - 4 do
    begin
      var P := PairAt((Block.PC + Cardinal(I) * 8) and FCodeMask, I);
      var Upper := P.Upper;
      if (Upper and $7E000000) <> 0 then
        Break;
      if (Upper and $80000000) <> 0 then
      begin
        if ((Upper and $7FFFFFFF) <> $2FF) or (Numerical.ImmediateCount = Length(Numerical.Immediate)) then
          Break;
        ImmediateReg := 34 + Numerical.ImmediateCount;
        for var K := 0 to 3 do
          Numerical.Immediate[Numerical.ImmediateCount].UW[K] := P.Lower;
        Inc(Numerical.ImmediateCount);
      end
      else if P.Lower <> $8000033C then
        Break;
      var F := Upper and $3F;
      var IsACC := F >= $3C;
      if IsACC then
        F := ((Upper shr 4) and $7C) or (Upper and 3);
      if not (IsACC and (F = $2F)) then
      begin
        var Mask := (Upper shr 21) and 15;
        if Mask = 0 then
          Break;
        var IsFixed := IsACC and (F in [$10,$14]);
        var IsSelect := not IsACC and (F in [$10..$17,$1D,$1F,$2B,$2F]);
        var IsProduct := F in [$08..$0B,$18..$1B,$1E,$23,$29,$2A];
        var IsAdd := F in [$00..$03,$22,$28];
        if not (IsFixed or IsSelect or IsProduct or IsAdd) then
          Break;
        if IsFixed and (Mask <> 15) then
          Break;
        if (IsProduct and (F in [$08..$0B,$23,$29])) and ((Mask and not ACCWritten) <> 0) then
          Break;
        if P.SetsFlags <> (IsProduct or IsAdd) then
          Break;
        if P.SetsFlags then
        begin
          if Needed[Event] then
            Break;
          Inc(Event);
        end;
        var Term: PPS2VUWideLoopTerm := @Numerical.Terms[Numerical.Count];
        Term.SourceA := ((Upper shr 11) and 31) * 16;
        Term.SourceB := ((Upper shr 16) and 31) * 16;
        Term.Broadcast := 4;
        var Dest := Integer((Upper shr 6) and 31);
        if IsFixed then
        begin
          Dest := (Upper shr 16) and 31;
          if F = $10 then
            Term.Operation := 6
          else
            Term.Operation := 4;
        end
        else
        begin
          if F in [$00..$03,$08..$0B,$10..$1B] then
            Term.Broadcast := Upper and 3
          else if F in [$1D..$1F,$22,$23] then
            Term.SourceB := ImmediateReg * 16;
          if IsSelect then
            Term.Operation := 2 + Ord(F in [$10..$13,$1D,$2B])
          else if IsAdd then
            Term.Operation := 7
          else
            Term.Operation := Ord(F in [$08..$0B,$23,$29]);
          if IsACC then
          begin
            Dest := 32;
            ACCWritten := ACCWritten or Mask;
          end;
        end;
        if Dest = 0 then
          Term.Destination := $FFFFFFFF
        else
        begin
          Term.Destination := Dest * 16;
          if Dest < 32 then
            Numerical.Written := Numerical.Written or (Cardinal(1) shl Dest);
        end;
        Term.Mask := VectorLaneMask(Mask);
        if (Term.Operation = 7) or ((Term.Operation = 1) and (Mask <> 15)) then
          Numerical.NeedsPrecision := True;
        Inc(Numerical.Count);
        if not ((F in [$08..$0B]) or (IsACC and (F in [$18..$1B]))) then
          Inc(OtherTerms);
      end;
      // A later original range selector may be used beyond the region.
      // Leave that entire shape to the established native emitters.
      if (I <> First) and (RangeStarts[I] <> 0) then
        Exit;
      Numerical.PairCount := I - First + 1;
      Numerical.ACCMask := ACCWritten;
    end;
    if (Numerical.Count < 8) or (OtherTerms < 3) then
      Exit;
    CertifyNumericalTerms(Slice(Numerical.Terms, Numerical.Count), 16, 1);
    Result := True;
  end;


  // Adjacent full postincrement transfers use one raw VI. No other lower
  // operation can observe it, and the final three pairs retain VI history.
  // An accumulator MULA lane may start a separate staged chain.
  function PostIncrementBase(const P: TPS2VUPair): Integer;
  begin
    Result := 0;
    if not P.NativeCandidate or ((P.Upper and $FE000000) <> 0) then
      Exit;
    if ((P.Upper and $3F) >= $3C) and
      ((((P.Upper shr 4) and $7C) or (P.Upper and 3)) in [$18..$1B]) then
      Exit;
    case P.Lower and $FFE007FF of
      $81E0037C:
        Result := (P.Lower shr 11) and 15;
      $81E0037D:
        Result := (P.Lower shr 16) and 15;
    end;
  end;

  // Pure lower integer work before the final VI history has no intervening
  // observer, upper result, flag event or memory access. Keep the live VI
  // values in scratch registers and emit only the final canonical writes.
  function EmitIntegerSpan(First: Integer): Integer;
  const
    Slots: array[0..5] of TJitReg = (jrT1, jrT2, jrT3, jrT4, jrT5, jrT6);
  var
    Ops: array[0..PS2VUBlockPairs - 1] of TPS2VUIntALU;
    Registers: array[0..High(Slots)] of Integer;
    Cached: array[0..15] of Integer;
    Count: Integer;

    function Sources(const Op: TPS2VUIntALU): Cardinal;
    begin
      Result := Cardinal(1) shl Op.SourceA;
      if not Op.Immediate then
        Result := Result or (Cardinal(1) shl Op.SourceB);
    end;

    function Operand(Reg: Integer): TJitOp;
    begin
      if Cached[Reg] >= 0 then
        Result := JReg(Slots[Cached[Reg]])
      else
        Result := JMem(jrS3, Reg * 4);
    end;

    function ReadLater(Reg, FirstOp: Integer): Boolean;
    begin
      Result := False;
      var Bit := Cardinal(1) shl Reg;
      for var K := FirstOp to Count - 1 do
        if Ops[K].Dest > 0 then
        begin
          if (Sources(Ops[K]) and Bit) <> 0 then
            Exit(True);
          if Ops[K].Dest = Reg then
            Exit;
        end;
    end;

    procedure Flush(Slot: Integer);
    begin
      var Reg := Registers[Slot];
      if Reg < 0 then
        Exit;
      J.Move(jw32, JMem(jrS3, Reg * 4), JReg(Slots[Slot]));
      Cached[Reg] := -1;
      Registers[Slot] := -1;
    end;

  begin
    Result := First;
    Count := 0;
    var Written: Cardinal := 0;
    var Reused := False;
    for var K := First to Block.PairCount - 4 do
    begin
      var P := PairAt((Block.PC + Cardinal(K) * 8) and FCodeMask, K);
      if not P.NativeCandidate or (P.Upper <> $000002FF) then
        Break;
      var Op := DecodeIntegerLower(P.Lower);
      if Op.Dest < 0 then
        Break;
      Ops[Count] := Op;
      Inc(Count);
      if Op.Dest > 0 then
      begin
        var Bit := Cardinal(1) shl Op.Dest;
        Reused := Reused or ((Written and (Sources(Op) or Bit)) <> 0);
        Written := Written or Bit;
      end;
    end;
    if (Count < 3) or not Reused then
      Exit;
    var Live: Cardinal := $FFFF;
    for var K := Count - 1 downto 0 do
      if Ops[K].Dest > 0 then
      begin
        var Bit := Cardinal(1) shl Ops[K].Dest;
        if (Live and Bit) = 0 then
          Ops[K].Dest := 0
        else
          Live := (Live and not Bit) or Sources(Ops[K]);
      end;
    FillChar(Registers, SizeOf(Registers), $FF);
    FillChar(Cached, SizeOf(Cached), $FF);
    ProfileMark('lower');
    for var K := 0 to Count - 1 do
    begin
      var Op := Ops[K];
      if Op.Dest <= 0 then
        Continue;
      var Slot := Cached[Op.Dest];
      var Keep := ReadLater(Op.Dest, K + 1);
      if (Slot < 0) and Keep then
        for var R := 0 to High(Slots) do
          if Registers[R] < 0 then
          begin
            Slot := R;
            Break;
          end;
      // The old cached destination may be the right operand. Use the
      // scratch result in that case, until both original inputs are read.
      var A := Operand(Op.SourceA);
      var B := JImm(Op.Imm);
      if not Op.Immediate then
        B := Operand(Op.SourceB);
      var D := JT0;
      if Slot >= 0 then
      begin
        var Reg := Slots[Slot];
        if (B.Kind <> okReg) or (B.Reg <> Reg) or ((A.Kind = okReg) and (A.Reg = Reg)) then
          D := JReg(Reg);
      end;
      if (A.Kind <> okReg) or (A.Reg <> D.Reg) then
        J.Move(jw32, D, A);
      J.Alu(Op.Alu, jw32, D, B);
      if Op.Truncate16 then
        J.Alu(jaAnd, jw32, D, JImm($FFFF));
      if Slot >= 0 then
      begin
        if D.Reg <> Slots[Slot] then
          J.Move(jw32, JReg(Slots[Slot]), D);
        Registers[Slot] := Op.Dest;
        Cached[Op.Dest] := Slot;
        if not Keep then
          Flush(Slot);
      end
      else
        J.Move(jw32, JMem(jrS3, Op.Dest * 4), D);
      // A final read frees its source slot for a subsequent independent VI.
      for var R := 0 to High(Slots) do
        if (Registers[R] >= 0) and not ReadLater(Registers[R], K + 1) then
          Flush(R);
    end;
    for var R := 0 to High(Slots) do
      Flush(R);
    Result := First + Count;
  end;

  // The next upper reads Fs before changing jv0. No intervening kick,
  // helper or lower VF read can observe the intermediate memory value.
  function ForwardTarget(P: PPS2VUPair): Integer;
  begin
    Result := 0;
    var Op := P.Upper;
    if ((Op and $3F) >= $2E) or (((Op shr 21) and 15) <> 15) then
      Exit;
    if ((Op and $80000000) = 0) and (P.Lower <> $8000033C) and
      not ((P.Lower shr 25) in [$08, $09, $20, $21, $24, $25, $28, $29, $2C..$2F]) then
      Exit;
    var Dest := Integer((Op shr 6) and 31);
    if Integer((Op shr 11) and 31) = Dest then
      Result := Dest;
  end;

  // No pair in this body reads the queues. Write each actual result to
  // all its final destinations, including duplicate retired slots.
  procedure StoreFinalEvent(Event: Integer);
  begin
    J.Move(jw32, JT0, M(@S.MAC));
    J.Move(jw32, JT1, M(@S.Status));
    if Event = BaseEvent then
    begin
      J.Move(jw32, M(@S.MACBase), JT0);
      J.Move(jw32, M(@S.StatusBase), JT1);
    end;
    for var K := 0 to 3 do
      if Slots[K] = Event then
      begin
        J.Move(jw32, M(@S.FlagQMAC[K]), JT0);
        J.Move(jw32, M(@S.FlagQStatus[K]), JT1);
      end;
  end;

  procedure FinishDirectFlags(LastCycle: Integer; ClipKnown: Boolean);
  begin
    // No new CLIP events. Only the incoming CLIP queue can still land.
    var Empty := J.NewLabel;
    J.Branch(jcEq, jw32, M(@S.ClipQCount), JImm(0), Empty);
    J.Move(jw64, JT0, JS1);
    J.Alu(jaAdd, jw64, JT0, JImm(LastCycle));
    J.Call(@TPS2VUCore.DrainClip, [JSelf, JT0]);
    J.Bind(Empty);
    if not ClipKnown then
      Copy32(M(@FClipVisible).Disp, M(@S.ClipBase).Disp);
    for var K := 0 to 3 do
    begin
      J.Move(jw64, JT0, JS1);
      J.Alu(jaAdd, jw64, JT0, JImm(EventReady[Slots[K]]));
      J.Move(jw64, M(@S.FlagQReady[K]), JT0);
    end;
    J.Move(jw32, M(@S.FlagQCount), JImm(LiveCount));
  end;

  procedure ReplayQueues(const FlagQ, ClipQ, FlagEmpty, ClipEmpty: TPS2VUQueueSim;
    Fixed, Generic, WholeQueueKnown: Boolean; LastCycle, ClipEvents: Integer);
  begin
    // The queues as worked out for the incoming ones found (see above), else
    // replayed at run time.
    var Tail := J.NewLabel;
    var dynamic := J.NewLabel;
    var FlagDone := J.NewLabel;
    if Fixed then
      Materialize(FlagQ, False)
    else
    begin
      for var V := 0 to 1 do
      begin
        var Q := FlagQ;
        if V = 1 then
        begin
          if FlagQ.Valid and SameQueue(FlagQ, FlagEmpty) then
            Break;
          Q := FlagEmpty;
        end;
        if not Q.Valid then
          Continue;
        var Next := J.NewLabel;
        CheckQueue(Q, False, Next);
        Materialize(Q, False);
        J.Jump(FlagDone);
        J.Bind(Next);
      end;
      J.Jump(dynamic);
    end;
    J.Bind(FlagDone);
    if Fixed then
      Materialize(ClipQ, True)
    else
    begin
      for var V := 0 to 1 do
      begin
        var Q := ClipQ;
        if V = 1 then
        begin
          if ClipQ.Valid and SameQueue(ClipQ, ClipEmpty) then
            Break;
          Q := ClipEmpty;
        end;
        if not Q.Valid then
          Continue;
        var Next := J.NewLabel;
        CheckQueue(Q, True, Next);
        Materialize(Q, True);
        J.Jump(Tail);
        J.Bind(Next);
      end;
      // (The flag queue is final: no entry of it lands by the last issue.)
      if ClipEvents > 0 then
        J.Move(jw32, M(@FJitClipCount), JImm(ClipEvents));
      J.Move(jw64, JT5, JS1);
      J.Alu(jaAdd, jw64, JT5, JImm(LastCycle));
      J.Call(@TPS2VUCore.FinishFastFlags, [JSelf, JImm(0), JT5, JT5]);
    end;
    J.Jump(Tail);
    J.Bind(dynamic);
    // (The clip queue as the last pair leaves it: drained to its issue.)
    if ClipEvents > 0 then
      J.Move(jw32, M(@FJitClipCount), JImm(ClipEvents));
    J.Move(jw64, JT5, JS1);
    J.Alu(jaAdd, jw64, JT5, JImm(LastCycle));
    if Generic then
    begin
      J.Move(jw64, JT0, JS1);
      J.Alu(jaAdd, jw64, JT0, JImm(LastCycle));
      J.Call(@TPS2VUCore.FinishFastFlags, [JSelf, JImm(EventCount), JT0, JT5]);
    end
    else if WholeQueueKnown then
    begin
      var NoClip := J.NewLabel;
      if ClipEvents = 0 then
        J.Branch(jcEq, jw32, M(@S.ClipQCount), JImm(0), NoClip);
      J.Move(jw64, JT0, JS1);
      J.Alu(jaAdd, jw64, JT0, JImm(LastCycle));
      J.Call(@TPS2VUCore.FinishFastFlags, [JSelf, JImm(0), JT0, JT5]);
      J.Bind(NoClip);
      J.Move(jw32, JT0, M(@S.ClipBase));
      J.Move(jw32, M(@FClipVisible), JT0);
    end
    else
    begin
      J.Move(jw64, JT0, JS1);
      J.Alu(jaAdd, jw64, JT0, JImm(3));
      J.Call(@TPS2VUCore.FinishFastFlags, [JSelf, JImm(PrefixCount), JT0, JT5]);
    end;
    // (Generic: FinishFastFlags left the whole queue.)
    if not Generic then
    begin
      if WholeQueueKnown and J.HasVectors and (FIndex = 1) then
        StoreFlagSlots(Slots)
      else
        for var K := 0 to 3 do
          if Slots[K] >= 0 then
          begin
            // The state keeps MAC and status in separate arrays, not interleaved.
            J.Move(jw32, JT0, M(@FJitEvents[Slots[K]].MAC));
            J.Move(jw32, M(@S.FlagQMAC[K]), JT0);
            J.Move(jw32, JT0, M(@FJitEvents[Slots[K]].Status));
            J.Move(jw32, M(@S.FlagQStatus[K]), JT0);
            J.Move(jw64, JT0, JS1);
            J.Alu(jaAdd, jw64, JT0, JImm(EventReady[Slots[K]]));
            J.Move(jw64, M(@S.FlagQReady[K]), JT0);
          end;
      if BaseEvent >= 0 then
      begin
        J.Move(jw32, JT0, M(@FJitEvents[BaseEvent].MAC));
        J.Move(jw32, M(@S.MACBase), JT0);
        J.Move(jw32, JT0, M(@FJitEvents[BaseEvent].Status));
        J.Move(jw32, M(@S.StatusBase), JT0);
      end;
      J.Move(jw32, M(@S.FlagQCount), JImm(LiveCount));
    end;
    J.Bind(Tail);
  end;

  procedure EmitBody(const FlagQ, ClipQ: TPS2VUQueueSim; Fixed: Boolean; ResumeStage: Boolean = False; DrainPoll: Boolean = False);
  var
    Needed: array[0..PS2VUBlockPairs - 1] of Boolean;
    StageKinds: array[0..PS2VUBlockPairs - 1] of TPS2VUStagedMaddKind;
    StageGroups, StageQuotients: array[0..PS2VUBlockPairs - 1] of Byte;
    StagePlan: PPS2VUMatrixStage;
    StagedPast, QLatency: Integer;
    Transfers: array[0..PS2VUPlanPairs - 1] of TPS2VUTransfer;
    StoreBase, StoreSkip, StoreCount: Integer;
    LoadBase, LoadCount: Integer;
    ExtraBase, ExtraCount: Integer;

    ReadQuad: array[jrT2..jrT3] of Integer;
    NextAddress: TJitReg;

    // ILW and masked LQ with upper NOP leave T2/T3 free. Keep the
    // addresses only: each field is still read at its original pair.
    function PlanFieldRead(const P: TPS2VUPair; var Reuse: Boolean): TJitReg;
    begin
      Result := jrT3;
      var Op := P.Lower;
      var Kind := Op shr 25;
      var Mask := (Op shr 21) and 15;
      var Dest := Integer((Op shr 16) and 31);
      if (P.Upper <> $000002FF) or (Mask = 0) or not (((Kind = $04) and ((Dest and 15) <> 0))
        or ((Kind = $00) and (Dest <> 0) and (Mask <> 15))) then
      begin
        ReadQuad[jrT2] := -1;
        ReadQuad[jrT3] := -1;
        Exit;
      end;
      var Key := Integer(Op and $7BFF);
      for var R := jrT2 to jrT3 do
        if ReadQuad[R] = Key then
        begin
          Reuse := True;
          Result := R;
          Break;
        end;
      if not Reuse then
      begin
        Result := NextAddress;
        ReadQuad[Result] := Key;
        if NextAddress = jrT3 then
          NextAddress := jrT2
        else
          NextAddress := jrT3;
      end;
      // ILW can replace either base, including its own.
      if Kind = $04 then
        for var R := jrT2 to jrT3 do
          if (ReadQuad[R] shr 11) = (Dest and 15) then
            ReadQuad[R] := -1;
    end;

    // T6 holds the prepared batch and T5 an optional data pointer. Stop
    // before any helper, VI arithmetic or four-temporary rotated move.
    procedure PlanLoads(Past: Integer);
    var
      Counts: array[0..15] of Integer;
    begin
      FillChar(Counts, SizeOf(Counts), 0);
      var Step := 0;
      var LastDiv := -1;
      var I := 0;
      while I < Past do
      begin
        var Op := Block.Words[I * 2];
        if (RangeStarts[I] <> 0) or ((Block.Words[I * 2 + 1] and $80000000) <> 0)
          or ((StageKinds[I] = smNone) and (Block.Words[I * 2 + 1] <> $000002FF)) then
          Break;
        case Op and $FE0007FF of
          $8000033C, $8000043D: ; // MOVE, RGET
          $8000043C: // RNEXT; RINIT and RXOR end the prefix
            begin
              Inc(Step);
              if Step <= 5 then
                Transfers[I].RandomStep := Step;
            end;
          $8000033D:
            if ((Op shr 21) and 15) = 15 then
              Break;
          $800003BC:
            begin
              if StageQuotients[I] = 0 then
                Break;
              // Every Q reader in this prefix uses its prepared result.
              // The last DIV lands the preceding quotient and issues its own.
              if LastDiv >= 0 then
              begin
                Transfers[I].PriorQuotient := StageQuotients[LastDiv];
                Transfers[LastDiv].PriorQuotient := -1;
              end;
              LastDiv := I;
            end;
          $8000037C:
            begin
              var Base := (Op shr 11) and 15;
              if (((Op shr 21) and 15) <> 15) or (((Op shr 16) and 31) = 0) then
                Counts[Base] := -1
              else if Counts[Base] >= 0 then
                Inc(Counts[Base]);
            end;
          $8000037D:
            Counts[(Op shr 16) and 15] := -1;
        else
          Break;
        end;
        Transfers[I].VertexBase := True;
        Inc(I);
      end;
      for var R := 1 to 15 do
        if (Counts[R] >= 4) and (Counts[R] > LoadCount) then
        begin
          LoadBase := R;
          LoadCount := Counts[R];
        end;
      if LoadCount = 0 then
        Exit;
      for var K := 0 to I - 1 do
      begin
        var Op := Block.Words[K * 2];
        if ((Op and $FFE007FF) = $81E0037C) and (Integer((Op shr 11) and 15) = LoadBase) then
          Transfers[K].Kept := vpiLinearLoad;
      end;
    end;

    // In the call-free prepared prefix jv3 is free between transfers.
    // Keep an LQI there only when a single full SQI reads it and the
    // next stream load replaces all fields. Neither RAM access moves.
    procedure PlanForwardQuads(Past: Integer);
    begin
      var Load := -1;
      var Store := -1;
      var Reg := 0;
      for var K := 0 to Past - 1 do
      begin
        if not Transfers[K].VertexBase then
          Break;
        var P := PairAt((Block.PC + Cardinal(K) * 8) and FCodeMask, K);
        if (P.U.S1 = Reg) or (P.U.S2 = Reg) or (P.U.Dest = Reg) then
          Reg := 0;
        if Transfers[K].Kept = vpiLinearLoad then
        begin
          var Dest := Integer((P.Lower shr 16) and 31);
          if (Reg <> 0) and (Dest = Reg) and (Store >= 0) then
          begin
            Transfers[Load].ForwardQuad := True;
            Transfers[Store].ForwardQuad := True;
          end;
          Load := K;
          Store := -1;
          Reg := Dest;
          if P.U.Dest = Reg then
            Reg := 0;
        end
        else if Reg <> 0 then
        begin
          if (WrittenVF(P^) and (Cardinal(1) shl Reg)) <> 0 then
            Reg := 0
          else if (P.L.S1 = Reg) or (P.L.S2 = Reg) then
          begin
            if (Store < 0) and (Transfers[K].Kept = vpiLinear) and ((P.Lower and $FFE007FF) = $81E0037D) then
              Store := K
            else
              Reg := 0;
          end;
        end;
      end;
    end;

    // T4 can hold a second output pointer until a live status update
    // or a three-field MR32 needs it. T5/T6 keep their original roles.
    procedure PlanExtraStores(Past: Integer);
    var
      Counts: array[0..15] of Integer;
    begin
      FillChar(Counts, SizeOf(Counts), 0);
      var Event := 0;
      var I := 0;
      while (I < Past) and Transfers[I].VertexBase do
      begin
        var P := PairAt((Block.PC + Cardinal(I) * 8) and FCodeMask, I);
        if P.SetsFlags then
        begin
          if Needed[Event] then
            Break;
          Inc(Event);
        end;
        var Op := P.Lower;
        case Op and $FE0007FF of
          $8000033D:
            if ((Op shr 21) and 15) in [7, 11, 13, 14, 15] then
              Break;
          $8000037C:
            Counts[(Op shr 11) and 15] := -1;
          $8000037D:
            begin
              var Base := (Op shr 16) and 15;
              if (((Op shr 21) and 15) <> 15) or (Transfers[I].Kept <> vpiNone) then
                Counts[Base] := -1
              else if Counts[Base] >= 0 then
                Inc(Counts[Base]);
            end;
        end;
        Inc(I);
      end;
      for var R := 1 to 15 do
        if (Counts[R] >= 3) and (Counts[R] > ExtraCount) then
        begin
          ExtraBase := R;
          ExtraCount := Counts[R];
        end;
      if ExtraCount = 0 then
        Exit;
      for var K := 0 to I - 1 do
      begin
        var Op := Block.Words[K * 2];
        if ((Op and $FFE007FF) = $81E0037D) and (Integer((Op shr 16) and 15) = ExtraBase) then
          Transfers[K].Kept := vpiExtraStore;
      end;
    end;

    // The address guard runs before the first pair. Account for earlier
    // increments, including partial transfers, but no other VI writers.
    function LinearStores(Last, Count: Integer; const Links: array of Integer): Boolean;
    begin
      Result := False;
      if Count < 4 then
        Exit;
      var First := Last;
      for var K := 1 to Count do
      begin
        if (Block.Words[First * 2] and $FFE007FF) <> $81E0037D then
          Exit;
        if K < Count then
          First := Links[First];
      end;
      var Base := Integer((Block.Words[First * 2] shr 16) and 15);
      var Skip := 0;
      for var I := 0 to First - 1 do
      begin
        if (Block.Words[I * 2 + 1] and $80000000) <> 0 then
          Continue;
        var Op := Block.Words[I * 2];
        case Op and $FE0007FF of
          $8000033C, $8000033D, $800003BC..$800003BF, $8000043C..$8000043F:
            Continue;
          $8000037C, $8000037D:
            if VIWritten(Op, 0) = Base then
              Inc(Skip);
        else
          Exit;
        end;
      end;
      StoreBase := Base;
      StoreSkip := Skip;
      StoreCount := Count;
      Result := True;
    end;

    procedure BeginStream(Base: TJitReg; Count: Integer);
    begin
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
      // The whole span is accessed before the next observer. The
      // last four markers may overlap the preceding group but never spill.
      if PS2VectorAVX2 then
      begin
        if Count < 4 then
        begin
          for var K := 0 to Count - 1 do
            J.StoreIndexedByte(jrSelf, Base, M(@FTouched).Disp + K, 1);
        end
        else
        begin
          J.Move(jw64, JT0, JReg(Base));
          J.Alu(jaAdd, jw64, JT0, JSelf);
          for var K := 0 to (Count - 1) div 4 do
            J.Move(jw32, JMem(jrT0, M(@FTouched).Disp + Min(K * 4, Count - 4)), JImm($01010101));
        end;
      end;
{$ENDIF}
      J.Shift(jsShl, jw64, Base, 4);
      J.Alu(jaAdd, jw64, JReg(Base), JS2);
    end;

    // Full loads with upper NOPs cannot observe intermediate state.
    // For LQI take the whole VI group or leave it to the retained path.
    function EmitLoadSpan(First: Integer; PostPast: Integer = 0): Integer;
    begin
      Result := First;
      var Op := Block.Words[First * 2];
      var Base := Integer((Op shr 11) and 15);
      var Offset := Integer(Op and $3FF);
      var Count := 0;
      if PostPast > First then
      begin
        // PostIncrementBase already proved the common nonzero base.
        for var K := First to PostPast - 1 do
          if (Block.Words[K * 2 + 1] <> $000002FF) or ((Block.Words[K * 2] and $FFE007FF) <> $81E0037C)
            or ((Block.Words[K * 2] and $1F0000) = 0) then
            Exit;
        Offset := 0;
        Count := PostPast - First;
      end
      else
        for var K := First to Block.PairCount - 4 do
        begin
          var L := Block.Words[K * 2];
          if (Block.Words[K * 2 + 1] <> $000002FF) or ((L and $FFE00000) <> $01E00000)
            or ((L and $1F0000) = 0) or (Integer((L shr 11) and 15) <> Base)
            or (Integer(L and $3FF) <> ((Offset + Count) and $3FF)) then
            Break;
          Inc(Count);
        end;
      if Count < 2 then
        Exit;
      Result := First + Count;
      for var K := First to Result - 1 do
        KeepForget((Block.Words[K * 2] shr 16) and 31);
      ProfileMark('lower');
      var Wrap := J.NewLabel;
      var Done := J.NewLabel;
      J.Move(jw32, JT1, JMem(jrS3, Base * 4));
      if PostPast > First then
        J.Move(jw32, JS4, JT1);
      if Offset <> 0 then
        J.Alu(jaAdd, jw32, JT1, JImm(Offset));
      J.Alu(jaAnd, jw32, JT1, JImm($3FF));
      J.Branch(jcGt, jw32, JT1, JImm($400 - Count), Wrap);
      BeginStream(jrT1, Count);
      for var K := First to Result - 1 do
      begin
        var Reg := Integer((Block.Words[K * 2] shr 16) and 31);
        J.VectorLoad(jv2, JMem(jrT1, (K - First) * 16));
        J.VectorStore(JMem(jrS0, Reg * 16), jv2);
      end;
      J.Jump(Done);
      J.Bind(Wrap);
      for var K := First to Result - 1 do
      begin
        var Reg := Integer((Block.Words[K * 2] shr 16) and 31);
        EmitIndexedQuadword(Reg, Base, Offset + K - First, False, False);
      end;
      J.Bind(Done);
      if PostPast > First then
      begin
        J.Alu(jaAdd, jw32, JS4, JImm(Count));
        J.Alu(jaAnd, jw32, JS4, JImm($FFFF));
        J.Move(jw32, JMem(jrS3, Base * 4), JS4);
      end;
    end;

    // Only the sticky Z/S groups are live before the first observed
    // event. The call-free prefix cannot flush them: its prepared DIVs
    // affect I/D only. Reduce equal lane masks before touching LazyMAC.
    procedure EmitStageFlags(Past: Integer);
    var
      Masks: array[0..PS2VUPlanPairs - 1] of Byte;
    begin
      var Events := 0;
      var Count := 0;
      var Stop := 0;
      while (Stop < Past) and Transfers[Stop].VertexBase do
      begin
        var P := PairAt((Block.PC + Cardinal(Stop) * 8) and FCodeMask, Stop);
        Masks[Stop] := 0;
        if P.SetsFlags then
        begin
          if Needed[Events] or (StageKinds[Stop] = smNone) then
            Break;
          Inc(Events);
          // Matrix intermediates are already included in the result MAC.
          if StageKinds[Stop] in [smResult, smNumerical, smFlagsOnly] then
          begin
            Masks[Stop] := VectorLaneMask((P.Upper shr 21) and 15);
            if Masks[Stop] = 0 then
              Break;
            Inc(Count);
          end;
        end;
        Inc(Stop);
      end;
      if Count < 4 then
        Exit;
      var Saturated := J.NewLabel;
      J.Move(jw32, JT0, M(@S.Status));
      J.Alu(jaAnd, jw32, JT0, JImm($C0));
      J.Branch(jcEq, jw32, JT0, JImm($C0), Saturated);
      var Started := False;
      for var Mask := 1 to 15 do
      begin
        var HaveGroup := False;
        for var K := 0 to Stop - 1 do
          if Masks[K] = Mask then
          begin
            Transfers[K].GroupFlags := True;
            var Source: PCardinal;
            if StageKinds[K] = smResult then
              Source := @FBlockMap.StagedMadd.MAC[StageGroups[K]]
            else
              Source := @FBlockMap.StagedVertexFlags[StageGroups[K]];
            var Flags := JMem(jrT6, Integer(NativeInt(Source) - NativeInt(@FBlockMap.StagedVertex[0])));
            if HaveGroup then
              J.Alu(jaOr, jw32, JT0, Flags)
            else
              J.Move(jw32, JT0, Flags);
            HaveGroup := True;
          end;
        if HaveGroup then
        begin
          J.Alu(jaAnd, jw32, JT0, JImm(Mask or (Mask shl 4)));
          if Started then
            J.Alu(jaOr, jw32, JT1, JT0)
          else
            J.Move(jw32, JT1, JT0);
          Started := True;
        end;
      end;
      J.Move(jw32, M(@FJitLazyMAC), JT1);
      J.Bind(Saturated);
      FLazyPending := True;
    end;

    procedure BeginStores;
    begin
      J.Move(jw32, JS4, JMem(jrS3, StoreBase * 4));
      if StoreSkip <> 0 then
        J.Alu(jaAdd, jw32, JS4, JImm(StoreSkip));
      J.Alu(jaAnd, jw32, JS4, JImm($3FF));
      J.Branch(jcGt, jw32, JS4, JImm($400 - StoreCount), StageFallback);
      BeginStream(jrS4, StoreCount);
    end;

    // The prepared prefix has no packet callbacks. Keep the longest VI
    // stream in S4 and address other streams relative to their original VI.
    // A lower op that might read or change a VI ends the current group.
    procedure PlanTransfers(Past: Integer);
    var
      Previous, Counts: array[0..15] of Integer;
    begin
      FillChar(Transfers, SizeOf(Transfers), 0);
      FillChar(Previous, SizeOf(Previous), $FF);
      FillChar(Counts, SizeOf(Counts), 0);
      var Longest := 0;
      var Last := -1;
      var Links: array[0..PS2VUPlanPairs - 1] of Integer;
      for var I := 0 to Past - 1 do
      begin
        var Op := Block.Words[I * 2];
        if (Block.Words[I * 2 + 1] and $80000000) <> 0 then
          Continue;
        var Base: Integer;
        case Op and $FFE007FF of
          $81E0037C:
            Base := (Op shr 11) and 15;
          $81E0037D:
            Base := (Op shr 16) and 15;
        else
          begin
            case Op and $FE0007FF of
              $8000033C, $8000033D, $800003BC..$800003BF, $8000043C..$8000043F:
                Continue; // MOVE, MR32, divider and random register operations
              $8000037C, $8000037D:
                begin
                  // A partial LQI or SQI updates only its own VI. The
                  // other streams keep their original bases and offsets.
                  if (Op and 1) = 0 then
                    Base := (Op shr 11) and 15
                  else
                    Base := (Op shr 16) and 15;
                  Previous[Base] := -1;
                  Counts[Base] := 0;
                  Continue;
                end;
            end;
            FillChar(Previous, SizeOf(Previous), $FF);
            FillChar(Counts, SizeOf(Counts), 0);
            Continue;
          end;
        end;
        if Base = 0 then
          Continue;
        Links[I] := Previous[Base];
        if Previous[Base] >= 0 then
          Transfers[Previous[Base]].Deferred := True;
        Transfers[I].Offset := Counts[Base];
        Previous[Base] := I;
        Inc(Counts[Base]);
        if Counts[Base] > Longest then
        begin
          Longest := Counts[Base];
          Last := I;
        end;
      end;
      if Longest < 2 then
        Exit;
      if LinearStores(Last, Longest, Links) then
      begin
        for var K := Longest downto 1 do
        begin
          Transfers[Last].Kept := vpiLinear;
          Last := Links[Last];
        end;
        Exit;
      end;
      for var I := Longest downto 1 do
      begin
        Transfers[Last] := Default(TPS2VUTransfer);
        if I = 1 then
          Transfers[Last].Kept := vpiFirst
        else if I = Longest then
          Transfers[Last].Kept := vpiLast
        else
          Transfers[Last].Kept := vpiMiddle;
        Last := Links[Last];
      end;
    end;

    // A prepared upper reads its operands from the batch, not the live
    // ACC. Preserve the final value of every lane and all original events.
    procedure PlanAccumulator(Past: Integer);
    begin
      var Live: Cardinal := $F;
      for var I := Past - 1 downto 0 do
      begin
        var Op := Block.Words[I * 2 + 1];
        case StageKinds[I] of
          smNone:
            if Op <> $000002FF then
              Live := $F;
          smAccumulator:
            begin
              if Live = 0 then
                StageKinds[I] := smIntermediate;
              Live := 0; // Matrix stages write all four fields.
            end;
          smNumerical:
            if (Op and $3F) >= $3C then
            begin
              var Mask := (Op shr 21) and $F;
              if (Live and Mask) = 0 then
                StageKinds[I] := smFlagsOnly;
              Live := Live and not Mask;
            end;
        end;
      end;
    end;

    // The incoming Q deadline is dynamic. After a divider issues inside
    // this straight schedule, its latency and all subsequent stalls are
    // known. Keep the same landing points and final delay as Land.
    procedure LandQ(Elapsed: Integer; Final: Boolean);
    begin
      if QLatency < 0 then
        Land(@S.QDelay, @S.PendingQ, @S.Q, Elapsed, Final)
      else if QLatency > 0 then
      begin
        if Elapsed >= QLatency then
        begin
          J.Move(jw32, JT0, M(@S.PendingQ));
          J.Move(jw32, M(@S.Q), JT0);
          J.Move(jw32, M(@S.QDelay), JImm(0));
          QLatency := 0;
        end
        else if Final then
          J.Move(jw32, M(@S.QDelay), JImm(QLatency - Elapsed));
      end;
    end;

    // A nonempty ISW with an upper NOP leaves its VI base and T3 intact.
    // Keep the last three pairs on the ordinary VI history path.
    function SameStoreQuad(I: Integer): Boolean;
    begin
      Result := False;
      if (I = 0) or (I >= Block.PairCount - 3) or (Region <> nil) or (Loop <> nil)
        or (FIndex <> 1) or not FVectorMemorySafe or (FDataMask <> $3FFF) then
        Exit;
      var Current := Block.Words[I * 2];
      var Previous := Block.Words[I * 2 - 2];
      Result := (Block.Words[I * 2 + 1] = $000002FF) and (Block.Words[I * 2 - 1] = $000002FF)
        and (Current shr 25 = $05) and (Previous shr 25 = $05)
        and ((Current and $01E00000) <> 0) and ((Previous and $01E00000) <> 0)
        and (((Current xor Previous) and $7BFF) = 0); // VI base and ten wrapped index bits
    end;

    // Only the last two pairs can branch. Before the final pair the
    // previous VI number is known, but its old value is still live even
    // when a stall has retired the write. SaveRun observes both words.
    procedure TailHistory(I, Reg: Integer);
    begin
      // A branch at entry reads the incoming delayed value directly.
      // Conditional branches never replace it with a write of their own.
      if (I = 0) and (Block.PairCount = 2) then
        FEmitBranchVI := IncomingVIHistory
      else if I >= Block.PairCount - 2 then
      begin
        var Previous := -1;
        if Plan.Issue[I] = Plan.Issue[I - 1] + 1 then
          Previous := VIWritten(Block.Words[2 * I - 2], Block.Words[2 * I - 1]);
        if I = Block.PairCount - 1 then
        begin
          if (Previous = -1) and (Reg = -1) and (NativeInt(@FBranchReg) = NativeInt(@FLoadReg) + SizeOf(FLoadReg)) then
            J.Move(jw64, M(@FLoadReg), JImm(-1))
          else
          begin
            J.Move(jw32, M(@FBranchReg), JImm(Previous));
            J.Move(jw32, M(@FLoadReg), JImm(Reg));
          end;
          J.Move(jw32, JT0, M(@FLoadOld));
          J.Move(jw32, M(@FBranchOld), JT0);
        end
        else
          FEmitBranchVI := Previous;
      end;
      if Reg >= 0 then
      begin
        J.Move(jw32, JT0, JMem(jrS3, Reg * 4));
        J.Move(jw32, M(@FLoadOld), JT0);
      end;
    end;

    procedure SelectStage(First, Event: Integer);
    begin
      var Parallel: TPS2VUParallelMaddRegion;
      var Past: Integer;
      var Divisions: UInt64;
      var Stage := Default(TPS2VUMatrixStage);
      if not PlanStagedMadd(First, Event, Needed, Parallel, Stage.Inputs, Past, StageKinds, StageGroups, StageQuotients, Divisions) then
        Exit;
      StagedPast := Past;
      Stage.Matrix := FBlockMap.KeepParallelMaddRegion(Parallel);
      if Divisions <> 0 then
      begin
        // Both the register file and the staging area outlive this code.
        // Bind field addresses, never their values, at compilation.
        Stage.Numerator := @PCardinal(@FVF[0])[(Divisions shr 32) and $FF];
        for var G := 0 to High(Stage.Divisors) do
        begin
          var Field := Integer((Divisions shr (G * 8)) and $FF);
          if Field < 128 then
            Stage.Divisors[G] := @PCardinal(@FVF[0])[Field]
          else
            Stage.Divisors[G] := @PCardinal(@FBlockMap.StagedMadd.Results[0])[Field - 128];
        end;
        var Vertex: TPS2VUVertexStage;
        if PlanVertexStage(First, StagedPast, StageKinds, StageGroups, StageQuotients, Vertex) then
        begin
          // A live event includes the physical slots left by retired
          // flags. Stop at the first one, even if the guest never reads it.
          var At := Event;
          for var K := First to StagedPast - 1 do
          begin
            var P := PairAt((Block.PC + Cardinal(K) * 8) and FCodeMask, K);
            if not P.SetsFlags then
              Continue;
            if Needed[At] or (StageKinds[K] = smNone) then
              Break;
            if StageKinds[K] = smNumerical then
              Inc(Vertex.StickyPrefix);
            Inc(At);
          end;
          Stage.Vertex := FBlockMap.KeepVertexStage(Vertex);
        end;
      end;
      StagePlan := FBlockMap.KeepMatrixStage(Stage);
    end;

  begin
    // (Where a run that branches back to its start goes round again.)
    var BodyStart := J.NewLabel;
    KickCount := 0;
    var CarryEnabled := (Region = nil) and (FIndex = 1) and FVectorMemorySafe and J.HasVectors
      and PS2VectorAVX512 and (Block.PairCount <= PS2VUPlanPairs);
    J.Bind(BodyStart);
    // The incoming divider deadline is dynamic, including on a back edge.
    // A longer delay requires the ordinary pair scheduler before any work.
    if Plan.FirstDivide >= 0 then
      J.Branch(jcGt, jw32, M(@S.QDelay), JImm(Plan.FirstDivide + 1), Stall);
    if CarryEnabled and (Loop <> nil) and (Block.PC = Loop.HeadPC) then
    begin
      var Original := J.NewLabel;
      J.Branch(jcNe, jw8, M(@FLoopInside), JImm(0), Original);
      J.Call(@TPS2VUCore.TryLoopMemo, [JSelf, JCtx, JImm(Int64(NativeUInt(Loop)))]);
      J.BranchTest(jcEq, jw64, JT0, JT0, Original);
      J.Branch(jcEq, jw64, JT0, JImm(2), Stale);
      J.Jump(Chain);
      J.Bind(Original);
    end;
    var Count := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count)));
    var Limit := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Limit)));
    var FlagEmpty := Default(TPS2VUQueueSim);
    FlagEmpty.Valid := True;
    Simulate(FlagEmpty, False);
    var ClipEmpty := Default(TPS2VUQueueSim);
    ClipEmpty.Valid := True;
    Simulate(ClipEmpty, True);
    EventCount := 0;
    PrefixCount := 0;
    var PC := Block.PC;
    for var I := 0 to Block.PairCount - 1 do
    begin
      if PairAt(PC, I).SetsFlags then
      begin
        EventReady[EventCount] := Plan.Issue[I] + 4;
        Inc(EventCount);
        if Plan.Issue[I] <= 3 then
          Inc(PrefixCount);
      end;
      PC := NextPC(PC, I + 1);
    end;
    FillChar(Slots, SizeOf(Slots), $FF);
    for var I := 0 to PrefixCount - 1 do
      Slots[I] := I;
    LiveCount := PrefixCount;
    BaseEvent := -1;
    for var I := PrefixCount to EventCount - 1 do
    begin
      DrainSymbols(EventReady[I] - 4);
      if LiveCount < 4 then
      begin
        Slots[LiveCount] := I;
        Inc(LiveCount);
      end;
    end;
    var LastCycle := Plan.Issue[Block.PairCount - 1];
    DrainSymbols(LastCycle);
    // Scheduled blocks enter with no pending branch. Only a branch just
    // before the last pair can supply a delayed PC. Keep the general
    // handling for fused regions, which also have an internal branch.
    var BeforeLast := (Block.PairCount - 2) * 2;
    var BranchOp := Block.Words[BeforeLast];
    var DelayedPC := (Region <> nil) or IsBranch(BranchOp, Block.Words[BeforeLast + 1]);
    var LocalTarget := DelayedPC and (Region = nil) and (FIndex = 1) and FVectorMemorySafe;
    // An unconditional branch always sets BranchTarget. Only another
    // branch in the delay slot could replace it before retirement.
    var DirectTarget := LocalTarget and ((BranchOp shr 25) in [$20, $21, $24, $25])
      and not IsBranch(Block.Words[BeforeLast + 2], Block.Words[BeforeLast + 3]);
    // A run shorter than the four cycles events take to land leaves incoming
    // events in the queue: every event is replayed at run time (Generic).
    var Generic := LastCycle < 3;
    // A run whose branch (in its last pair but one) goes back to its own start
    // may go round again within its code, without the entry's checks, where
    // they would all pass then: no end, its pipeline inputs ready again (the
    // results its last cycles issue too), the queues it leaves the ones it was
    // compiled for (with flag reads; any otherwise, and incoming entries all
    // landed, not Generic), and nothing else changed (no callback runs inside
    // a scheduled run). The branch, the budget and its trace window, and a kick
    // are looked at each time.
    var SelfLoop :=
      (Region = nil)
      and not Generic
      and ((Block.Words[(Block.PairCount - 2) * 2 + 1] and $40000000) = 0)
      and ((Block.Words[(Block.PairCount - 1) * 2 + 1] and $40000000) = 0);
    if SelfLoop then
    begin
      var BranchLo := Block.Words[(Block.PairCount - 2) * 2];
      var BranchHi := Block.Words[(Block.PairCount - 2) * 2 + 1];
      SelfLoop := ((BranchHi and $80000000) = 0) and ((BranchLo shr 25) in [$20, $21, $28, $29, $2C..$2F]);
      if SelfLoop then
      begin
        var Imm := Integer(BranchLo and $7FF);
        if Imm >= $400 then
          Dec(Imm, $800);
        SelfLoop := (Cardinal(Integer(Block.PC) + (Block.PairCount - 2) * 8 + 8 + Imm * 8) and FCodeMask) = Block.PC;
      end;
      for var R := 1 to 31 do
        for var K := 0 to 3 do
          if (Plan.ReadAt[R, K] >= 0)
            and (Plan.ReadAt[R, K] < 3)
            and (Plan.WriteAt[R, K] >= 0)
            and (Plan.WriteAt[R, K] + 4 > LastCycle + 1 + Plan.ReadAt[R, K]) then
            SelfLoop := False;
      if Fixed and not (LeavesAsFound(FlagQ, LastCycle) and LeavesAsFound(ClipQ, LastCycle)) then
        SelfLoop := False;
    end;
    var WholeQueueKnown := (BaseEvent >= 0) and not Generic;
    for var I := 0 to 3 do
      WholeQueueKnown := WholeQueueKnown and (Slots[I] >= 0);
    // Check both specialized input shapes against the general replay.
    var DirectFlags := FVectorMemorySafe and (Region = nil) and not Fixed and WholeQueueKnown
      and (ClipEmpty.EvReady[0] = 0) and SameFlagTail(FlagEmpty) and (not FlagQ.Valid or SameFlagTail(FlagQ));
    var Passive := (Region = nil) and FVectorMemorySafe and not Fixed
      and (EventCount = 0) and (ClipEmpty.EvReady[0] = 0) and (FlagQ.Count0 = 0) and (ClipQ.Count0 = 0);
    // A scheduled predecessor already left the visible CLIP at its
    // base. Start and RestoreRun can enter with a different value. Only
    // a queue drain can change it inside either of these bodies.
    var ClipKnown := (Loop = nil) and (Passive or DirectFlags);
    if ClipKnown and not ResumeStage then
    begin
      Copy32(M(@FClipVisible).Disp, M(@S.ClipBase).Disp);
      if Plan.FirstDivide < 0 then
        FBlockMap.EmitFastEntry := J.Here;
    end;
    if DrainPoll then
    begin
      if not DirectFlags or (LiveCount < 2) or SelfLoop then
        Exit;
      // No intervening flag read or callback. Each still-live event
      // lands during the guaranteed wait. Simulate even the unused tail
      // positions exactly, since SaveRun exposes all four physical slots.
      DrainSymbols(LastCycle + 4);
    end;
    // The events whose MAC flag and status are read: by flag reads, into the
    // queue the run leaves (each way it may, see below) and S.MAC/S.Status
    // (the last). The others' only add sticky status bits (EmitLazyFlush).
    FillChar(Needed, SizeOf(Needed), Ord(Generic));
    if EventCount > 0 then
      Needed[EventCount - 1] := True;
    if not DrainPoll then
    begin
      NeedQueue(Needed, FlagQ);
      if not Fixed then
        NeedQueue(Needed, FlagEmpty);
    end;
    for var K := 0 to 3 do
      if Slots[K] >= 0 then
        Needed[Slots[K]] := True;
    if BaseEvent >= 0 then
      Needed[BaseEvent] := True;
    if not WholeQueueKnown then
      for var E := 0 to PrefixCount - 1 do
        Needed[E] := True;
    PC := Block.PC;
    for var I := 0 to Block.PairCount - 1 do
    begin
      var P := PairAt(PC, I);
      if ((P.Upper and $80000000) = 0)
        and ((P.Lower and $80000000) = 0)
        and ((P.Lower shr 25) in [$14, $16..$18, $1A, $1B]) then
        NeedSymbol(Needed, FlagQ.Visible[I]);
      PC := NextPC(PC, I + 1);
    end;
    StagedPast := 0;
    StagePlan := nil;
    FillChar(StageKinds, SizeOf(StageKinds), 0);
    FillChar(StageQuotients, SizeOf(StageQuotients), 0);
    // A staged result already has its own numerical guards. Select the
    // leading stage before classifying scalar operands; on refusal its
    // original pairs use the general arithmetic routines.
    if CarryEnabled then
      SelectStage(0, 0);
    var PreparedPast := 0;
    if not ResumeStage and not Fixed and not SelfLoop and (Loop = nil) and (StagePlan <> nil) and (StagePlan.Vertex <> nil) then
    begin
      PreparedPast := StagedPast;
      PlanAccumulator(PreparedPast);
    end;
    var BodyDynamic := DynamicInputs;
    // Walk backwards to group operands whose current values reach
    // a later MADD. Both halves read before the pair commits.
    var RangeUses: array[0..PS2VUPlanPairs - 1] of Cardinal;
    var LiveIn: Cardinal := 0;
    var BodyWritten: Cardinal := 0;
    if CarryEnabled then
      for var I := Block.PairCount - 1 downto 0 do
      begin
        var P := PairAt((Block.PC + Cardinal(I) * 8) and FCodeMask, I);
        var Written := WrittenVF(P^);
        BodyWritten := BodyWritten or Written;
        LiveIn := LiveIn and not Written;
        if StageKinds[I] = smNone then
          LiveIn := LiveIn or DynamicMasks[I];
        RangeUses[I] := LiveIn;
      end;
    var RangeKnown := LiveIn;
    var WrittenSoFar: Cardinal := 0;
    if not CarryEnabled and (FIndex = 1) then
      J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).CarryKnown))), JImm(0));
    if LiveIn <> 0 then
    begin
      var Known := J.NewLabel;
      J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).CarryKnown))));
      J.Alu(jaAnd, jw32, JT0, JImm(Integer(LiveIn)));
      J.Branch(jcEq, jw32, JT0, JImm(Integer(LiveIn)), Known);
      J.Call(@TPS2VUCore.PrepareMaddRangeInputs, [JSelf, JCtx, JImm(LiveIn)]);
      J.Bind(Known);
      J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).CarryValid))));
      J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeValid))), JT0);
    end
    else if BodyDynamic <> 0 then
      J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeValid))), JImm(0));
    FLazyPending := False;
    // A compound run may OR its result directly into the lazy flags.
    if (FIndex = 1) and PS2VectorAVX512 then
      J.Move(jw32, M(@FJitLazyMAC), JImm(0));
    if FVectorMemorySafe and J.HasVectors then
      KeepStart(J.VectorKeepCount);
    var Events := 0;
    var MaddPast := 0;
    var MaddDone: TJitLabel;
    var MixedPast := 0;
    var MixedDone: TJitLabel;
    QLatency := -1;
    var QBase := -1;
    var PBase := -1;
    var ClipEvents := 0;
    var LowerPast := 0;
    ReadQuad[jrT2] := -1;
    ReadQuad[jrT3] := -1;
    NextAddress := jrT3;
    var CacheReads := (Region = nil) and (Loop = nil) and (FIndex = 1) and FVectorMemorySafe and (FDataMask = $3FFF);
    var TransferFirst := -1;
    var TransferPast := 0;
    var TransferBase := 0;
    var KeepVI := (Region = nil) and (Loop = nil) and J.Has(jrS4) and CanIndexedQuadword($F);
    StoreCount := 0;
    LoadCount := 0;
    ExtraCount := 0;
    var StreamPast := 0;
    if KeepVI and (PreparedPast > 0) then
    begin
      // The final three pairs still need the exact per-pair VI history.
      StreamPast := Min(PreparedPast, Block.PairCount - 3);
      PlanTransfers(StreamPast);
      if (StoreCount > 0) and J.Has(jrT5) and J.Has(jrT6) then
      begin
        PlanLoads(StreamPast);
        if LoadCount > 0 then
          PlanForwardQuads(StreamPast);
        if J.Has(jrT4) then
          PlanExtraStores(StreamPast);
      end;
    end;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
    var TruncEnd := -1;
{$ENDIF}
    PC := Block.PC;
    for var I := 0 to Block.PairCount - 1 do
    begin
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
      // Amortize MXCSR changes over contiguous arithmetic. Stores can
      // advance XGKICK and call out. Conversions need the host rounding mode.
      if (I > TruncEnd) and (FIndex = 1) and not FLoopMemoModel and PS2VectorAVX2
        and not PS2VectorAVX512 and FVectorMemorySafe and J.HasVectors then
      begin
        var Scan := PC;
        var N := 0;
        for var K := I to Block.PairCount - 1 do
        begin
          var Candidate := PairAt(Scan, K);
          var H := Candidate.Upper;
          var L := Candidate.Lower;
          if not VectorLowerNoCall(L, H) or StoresVUData(L, H) then
            Break;
          var Op := H and $3F;
          if Op >= $3C then
          begin
            Op := ((H shr 4) and $7C) or (H and 3);
            if (Op in [$10..$17]) or (Op > $2F) then
              Break;
          end;
          if Candidate.SetsFlags then
            Inc(N);
          TruncEnd := K;
          Scan := NextPC(Scan, K + 1);
        end;
        if N >= 4 then
        begin
          J.Call(@StartRZ, [JAddr(jrSelf, M(@FSavedControl).Disp)]);
          FEmitRZ := True;
        end;
      end;
{$ENDIF}
      ProfileMark('fast-pair');
      var P := PairAt(PC, I);
      // Staging replaces upper arithmetic only. Its lower transfers still
      // retire in order, up to the next independent region selection.
      if KeepVI and (I >= StreamPast) and (I >= TransferPast) and (I >= MixedPast) and (I >= MaddPast)
        and (I < Block.PairCount - 4) then
      begin
        var Base := PostIncrementBase(P^);
        if Base > 0 then
        begin
          var Past := I + 1;
          var Stop := Block.PairCount - 3;
          if I < StagedPast then
            Stop := Min(Stop, StagedPast);
          while (Past < Stop) and
            (PostIncrementBase(PairAt((Block.PC + Cardinal(Past) * 8) and FCodeMask, Past)^) = Base) do
            Inc(Past);
          if Past - I >= 2 then
          begin
            TransferFirst := I;
            TransferPast := Past;
            TransferBase := Base;
          end;
        end;
      end;
      if CarryEnabled and (I > 0) and (I >= MixedPast) and (I >= MaddPast) and (I >= StagedPast) then
        SelectStage(I, Events);
      if StagePlan <> nil then
      begin
        KeepStart(0);
        if ResumeStage and (I = StageFirst) then
          J.Bind(StageFallback)
        else
        begin
          J.Call(@TPS2VUCore.PrepareMatrixStage, [JSelf, JCtx, JImm(Int64(NativeUInt(StagePlan)))]);
          // A published vertex batch proves both the matrix and all staged
          // quotients. On refusal resume here without repeating preparation.
          if (I > 0) and not Fixed and not ResumeStage and not SelfLoop and (Loop = nil)
            and (PreparedPast = 0) and (StagePlan.Matrix.Count = 4)
            and ((StagePlan.Vertex <> nil) or (StagePlan.Numerator = nil)) then
          begin
            // A matrix may start after its inputs have been loaded. The
            // fallback rejoins after KeepStart and preparation, so no
            // preceding pair, memory access or flag event runs twice.
            StageFirst := I;
            StageFallback := J.NewLabel;
            if StagePlan.Vertex <> nil then
              J.Branch(jcEq, jw64, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).StagedVertex))), JImm(0), StageFallback)
            else
              J.Branch(jcEq, jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).StagedMaddValid))), JImm(0), StageFallback);
            PreparedPast := StagedPast;
            PlanAccumulator(PreparedPast);
          end
          else if (I = 0) and (PreparedPast > 0) then
          begin
            StageFirst := 0;
            StageFallback := J.NewLabel;
            J.Move(jw64, JT6, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).StagedVertex))));
            J.BranchTest(jcEq, jw64, JT6, JT6, StageFallback);
            if LoadCount > 0 then
            begin
              J.Move(jw32, JT5, JMem(jrS3, LoadBase * 4));
              J.Alu(jaAnd, jw32, JT5, JImm($3FF));
              J.Branch(jcGt, jw32, JT5, JImm($400 - LoadCount), StageFallback);
            end;
            if ExtraCount > 0 then
            begin
              J.Move(jw32, JT4, JMem(jrS3, ExtraBase * 4));
              J.Alu(jaAnd, jw32, JT4, JImm($3FF));
              J.Branch(jcGt, jw32, JT4, JImm($400 - ExtraCount), StageFallback);
            end;
            if StoreCount > 0 then
              BeginStores;
            if ExtraCount > 0 then
              BeginStream(jrT4, ExtraCount);
            if LoadCount > 0 then
              BeginStream(jrT5, LoadCount);
            if StoreCount > 0 then
              EmitStageFlags(StreamPast);
          end;
        end;
        StagePlan := nil;
      end;
      if (FKeepCount <> 0) and (StageKinds[I] <> smNone) then
        KeepStart(0);
      // Volatile slots survive only the audited register helpers. An
      // ordinary helper may clobber them; preserve its ABI-stable prefix.
      if (FKeepCount > 0) and (FKeepCount < J.VectorKeepCount) and
        (I >= MixedPast) and (I >= MaddPast) and (StageKinds[I] = smNone) then
        FKeepCount := J.VectorKeepCount;
      var WriteBack := (Region = nil) and (I >= MixedPast) and (I >= MaddPast) and (StageKinds[I] = smNone) and VectorWriteBackPair(P^);
      if not WriteBack then
      begin
        KeepFlush;
        KeepStableOnly;
      end
      else if not RetainedIndexedStore(P^) then
      begin
        // The lower half reads the original register file before either
        // half commits. Other dirty vectors remain only in kept registers.
        KeepFlushRegister(P.L.S1);
        KeepFlushRegister(P.L.S2);
      end;
      var F := P.Upper and $3F;
      if F >= $3C then
        F := ((P.Upper shr 4) and $7C) or (P.Upper and 3);
      var Special := -1;
      if ((P.Upper and $80000000) = 0) and ((P.Lower and $8000003C) = $8000003C) then
        Special := Integer(((P.Lower shr 4) and $7C) or (P.Lower and 3));
      // Q and P as each pair's preparation leaves them: what was pending
      // when the run started (Base -1) or since the DIV/SQRT/RSQRT or EFU op
      // issued at Base lands after its latency; WAITQ/WAITP land it at once.
      // (A new DIV first lands the older Q itself; a new EFU op replaces a
      // P still pending.)
      if Special = $3B then
        LandQ(MaxInt, False)
      else if F in [$1C, $20, $21, $24, $25] then
        LandQ(Plan.Issue[I] - QBase, False);
      if Special = $7B then
        Land(@S.PDelay, @S.PendingP, @S.P, MaxInt, False)
      else if (Special = $64) or ((Special >= $70) and (Special <= $7E)) then
        Land(@S.PDelay, @S.PendingP, @S.P, Plan.Issue[I] - PBase, False);
      FEmitPriorQ := QLatency;
      if (Special >= $38) and (Special <= $3A) then
      begin
        QBase := Plan.Issue[I];
        if (FIndex = 1) and FVectorMemorySafe and (Region = nil) then
        begin
          if (I < StreamPast) and (Transfers[I].PriorQuotient < 0) then
            QLatency := 0 // No live Q to land before the next prepared DIV.
          else if Special = $3A then
            QLatency := 13
          else
            QLatency := 7;
        end;
      end;
      if (Special >= $70) and (Special <= $7E) and (Special <> $7B) then
        PBase := Plan.Issue[I];
      // (Branches take the pair's address as a constant. A branch is only in
      // the last pair but one: the pending flag, clear on entry, is cleared
      // again only after it.)
      FEmitPC := Integer(PC);
      if DelayedPC and not LocalTarget and ((I = Block.PairCount - 1) or ((Region <> nil) and (I = Region.Split - 1))) then
      begin
        J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).PC))), JImm(PC));
        J.Move(jw8, JT0, M(@S.BranchPending));
        J.Move(jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Branching))), JT0);
        J.Move(jw32, JT0, M(@S.BranchTarget));
        J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Target))), JT0);
        J.Move(jw8, M(@S.BranchPending), JImm(0));
      end;
      // Preparation rejects an in-flight packet and no staged lower
      // instruction can start one.
      var ReuseAddress := False;
      if (I >= PreparedPast) and StoresVUData(P.Lower, P.Upper) then
      begin
        // The rare in-progress kick call sees the same canonical VI as
        // before; its return value cannot leave a stale retained index.
        if (I < TransferPast) and (I > TransferFirst) then
          KickProgress(Plan.Issue[I], P.Lower, TransferBase)
        else if SameStoreQuad(I) then
        begin
          ReuseAddress := True;
          KickProgress(Plan.Issue[I], P.Lower, -1, P.Lower);
        end
        else
          KickProgress(Plan.Issue[I], P.Lower);
      end;
      // The final three pairs supply the branch operands. VU0's saved
      // history also retains the old value of an earlier integer write.
      if (FIndex = 0) and (I < Block.PairCount - 3) and (P.VIWrite > 0) then
      begin
        J.Move(jw32, JT0, JMem(jrS3, P.VIWrite * 4));
        J.Move(jw32, M(@FLoadOld), JT0);
      end;
      if (I >= Block.PairCount - 3) and (Region = nil) and (FIndex = 1) and FVectorMemorySafe then
        TailHistory(I, P.VIWrite)
      else if (I >= Block.PairCount - 3) or ((Region <> nil) and (I >= Region.Split - 3) and (I < Region.Split)) then
      begin
        // Scheduled stalls retire the same VI history as AdvanceCycles.
        if (I > 0) and (Plan.Issue[I] > Plan.Issue[I - 1] + 1) then
          J.Move(jw32, M(@FLoadReg), JImm(-1));
        EmitVIHistory(P^);
      end;
      FEmitClipSlot := -1;
      // (An I-bit pair's upper op is a CLIP all the same.)
      if ((P.Upper and $3F) >= $3C) and ((((P.Upper shr 4) and $7C) or (P.Upper and 3)) = $1F) then
      begin
        FEmitClipSlot := ClipEvents;
        FEmitClipIssue := Plan.Issue[I];
        Inc(ClipEvents);
      end;
      if Fixed then
      begin
        FEmitMACSrc := SymbolMAC(FlagQ.Visible[I]);
        FEmitStatusSrc := SymbolStatus(FlagQ.Visible[I]);
        FEmitClipSrc := SymbolClip(ClipQ.Visible[I]);
      end;
      FEmitLazyFlags := P.SetsFlags and not Needed[Events];
      FEmitStickyPoll := DrainPoll and FEmitLazyFlags;
      if RangeStarts[I] <> 0 then
      begin
        KeepFlush(RangeStarts[I]);
        KeepStableOnly;
        J.Call(@PS2SelectMaddRange, [JS0, JImm(RangeStarts[I]), M(@FAccMath[False])]);
        J.Move(jw64, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeMadd))), JT0);
        var General := J.NewLabel;
        var Selected := J.NewLabel;
        J.Move(jw64, JT1, JImm(Int64(NativeUInt(PS2MaddRangeNative))));
        J.Branch(jcNe, jw64, JT0, JT1, General);
        J.Move(jw64, JT0, JImm(Int64(NativeUInt(PS2MaddRangeCachedNative))));
        J.Jump(Selected);
        J.Bind(General);
        J.Move(jw64, JT0, M(@FAccMathCached[False]));
        J.Bind(Selected);
        J.Move(jw64, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeMaddCached))), JT0);
      end;
      if (I >= MixedPast) and (I >= MaddPast) and (I >= StagedPast) and (Region = nil) and (FIndex = 1)
        and FVectorMemorySafe and J.HasVectors and PS2VectorAVX512 and (I < Block.PairCount - 5)
        and (P.Lower = $8000033C) and ((P.Upper and $3F) in [$18..$1B, $1E, $2A]) then
      begin
        var MulWords: array[0..PS2VUBlockPairs * 2 - 1] of Cardinal;
        var WordCount := 0;
        for var K := I to Block.PairCount - 4 do
        begin
          var Term := PairAt((Block.PC + Cardinal(K) * 8) and FCodeMask, K);
          if not Term.SetsFlags or Needed[Events + K - I] or (RangeStarts[K] <> 0) then
            Break;
          MulWords[WordCount] := Term.Lower;
          MulWords[WordCount + 1] := Term.Upper;
          Inc(WordCount, 2);
        end;
        var Mul: TPS2VUParallelMulRegion;
        if PS2PlanParallelMul(Slice(MulWords, WordCount), Mul) then
        begin
          var MulPlan := FBlockMap.KeepParallelMulRegion(Mul);
          MixedPast := I + Mul.Count;
          MixedDone := J.NewLabel;
          var Fallback := J.NewLabel;
          KeepStart(0);
          J.Move(jw64, JT0, JImm(Int64(NativeUInt(PS2RegisterMathNativeFor(vrmMul, rmNearest)))));
          J.Branch(jcNe, jw64, M(@FMath[vrmMul]), JT0, Fallback);
          J.Call(@PS2MulParallelRegionRun, [JS0, M(@S.I), JImm(Int64(NativeUInt(MulPlan)))]);
          J.Branch(jcEq, jw32, JT0, JImm(-1), Fallback);
          J.Alu(jaOr, jw32, M(@FJitLazyMAC), JT0);
          J.Jump(MixedDone);
          J.Bind(Fallback);
        end;
      end;
      if (I >= MixedPast) and (I >= MaddPast) and (I >= StagedPast) and (Region = nil) and (FIndex = 1)
        and FVectorMemorySafe and J.HasVectors and PS2VectorAVX512 and (I < Block.PairCount - 10) then
      begin
        var Words: array[0..PS2VUBlockPairs * 2 - 1] of Cardinal;
        var WordCount := 0;
        for var K := I to Block.PairCount - 4 do
        begin
          var Term := PairAt((Block.PC + Cardinal(K) * 8) and FCodeMask, K);
          if not Term.SetsFlags or Needed[Events + K - I]
            or ((K <> I) and (RangeStarts[K] <> 0)) then
            Break;
          Words[WordCount] := Term.Lower;
          Words[WordCount + 1] := Term.Upper;
          Inc(WordCount, 2);
        end;
        var Loaded: TPS2VULoadedMaddRegion;
        if PS2PlanLoadedMadd(Slice(Words, WordCount), Loaded) then
        begin
          var LoadedPlan := FBlockMap.KeepLoadedMaddRegion(Loaded);
          MixedPast := I + Loaded.PairCount;
          MixedDone := J.NewLabel;
          var Fallback := J.NewLabel;
          KeepStart(0);
          J.Call(@TPS2VUCore.RunLoadedMaddRegion, [JSelf, JImm(Int64(NativeUInt(LoadedPlan)))]);
          J.Branch(jcEq, jw32, JT0, JImm(-1), Fallback);
          J.Alu(jaOr, jw32, M(@FJitLazyMAC), JT0);
          J.Jump(MixedDone);
          J.Bind(Fallback);
        end;
      end;
      if (I >= MixedPast) and (I >= MaddPast) and (I >= StagedPast) and (Region = nil) and (FIndex = 1)
        and FVectorMemorySafe and J.HasVectors and PS2VectorAVX512 and (I < Block.PairCount - 10) then
      begin
        var Mixed := Default(TPS2VUMaddRegion);
        var Inputs: Cardinal := 0;
        var Written: Cardinal := 0;
        var SkippedRanges: Cardinal := 0;
        for var K := I to Min(I + High(Mixed.Terms), Block.PairCount - 4) do
        begin
          var P2 := PairAt((Block.PC + Cardinal(K) * 8) and FCodeMask, K);
          var U := P2.Upper;
          if not P2.SetsFlags or Needed[Events + Mixed.Count] or (P2.Lower <> $8000033C)
            or (U shr 25 <> 0) or (((U shr 21) and 15) <> 15) then
            Break;
          var FunctionCode := U and $3F;
          var Acc := FunctionCode >= $3C;
          if Acc then
            FunctionCode := ((U shr 4) and $7C) or (U and 3);
          var Operation: Cardinal;
          if Acc and (FunctionCode in [$18..$1B]) then
            Operation := 0
          else if FunctionCode in [$08..$0B] then
          begin
            if Acc then
              Operation := 1
            else
              Operation := 2;
          end
          else
            Break;
          var Fs := (U shr 11) and 31;
          var Ft := (U shr 16) and 31;
          var Sources := (Cardinal(1) shl Fs) or (Cardinal(1) shl Ft);
          if (Sources and Written) <> 0 then
            Break;
          Inputs := Inputs or Sources;
          var Dest := (U shr 6) and 31;
          if (Operation = 2) and (Dest <> 0) then
            Written := Written or (Cardinal(1) shl Dest);
          Mixed.Terms[Mixed.Count].SourceA := Fs * 16;
          Mixed.Terms[Mixed.Count].SourceB := Ft * 16 + (U and 3) * 4;
          Mixed.Terms[Mixed.Count].Destination := Dest * 16;
          Mixed.Terms[Mixed.Count].Operation := Operation;
          if K <> I then
            SkippedRanges := SkippedRanges or RangeStarts[K];
          Inc(Mixed.Count);
        end;
        // A skipped selector must be proved too: later original code may
        // still use its pointer. All of its inputs are unchanged here.
        var Parallel: TPS2VUParallelMaddRegion;
        var Outputs := PS2PlanParallelOutputs(Mixed, Parallel);
        if ((Mixed.Count >= 8) or Outputs) and ((SkippedRanges and (not Inputs or Written)) = 0) then
        begin
          var ParallelPlan: PPS2VUParallelMaddRegion := nil;
          var Prefix := Mixed.Count;
          if Outputs then
            Prefix := Parallel.Groups + Parallel.Count - 1
          else if PS2PlanParallelMadd(Mixed, Parallel, True) then
          begin
            Prefix := Parallel.Count * Parallel.Groups;
            if Parallel.PartialCount <> 0 then
              Dec(Prefix, Parallel.Count - Parallel.PartialCount);
          end
          else
          begin
            // A span may enter with an ACC already in use. Keep that
            // scalar prefix, then let the next MULA start the independent
            // chains instead of swallowing them in the scalar region.
            var First := 1;
            while (First < Mixed.Count) and (Mixed.Terms[First].Operation <> 0) do
              Inc(First);
            if (First >= 8) and (Mixed.Count - First >= 8) then
            begin
              var Tail := Default(TPS2VUMaddRegion);
              Tail.Count := Mixed.Count - First;
              Move(Mixed.Terms[First], Tail.Terms[0], Tail.Count * SizeOf(TPS2VUMaddTerm));
              var Candidate: TPS2VUParallelMaddRegion;
              if PS2PlanParallelMadd(Tail, Candidate, True) then
                Prefix := First;
            end;
          end;
          if Prefix < Mixed.Count then
          begin
            // Keep the original immutable input certificate. Only selectors
            // inside this shorter region are bypassed; the rest still run.
            SkippedRanges := 0;
            for var K := 1 to Prefix - 1 do
              SkippedRanges := SkippedRanges or RangeStarts[I + K];
            Mixed.Count := Prefix;
            for var K := Prefix to High(Mixed.Terms) do
              Mixed.Terms[K] := Default(TPS2VUMaddTerm);
          end;
          if Parallel.Groups <> 0 then
            ParallelPlan := FBlockMap.KeepParallelMaddRegion(Parallel);
          var RegionPlan: PPS2VUMaddRegion := nil;
          if Mixed.Count >= 8 then
            RegionPlan := FBlockMap.KeepMaddRegion(Mixed);
          MixedPast := I + Mixed.Count;
          MixedDone := J.NewLabel;
          var Fallback := J.NewLabel;
          KeepStart(0);
          J.Move(jw64, JT0, JImm(Int64(NativeUInt(PS2RegisterMathNativeFor(vrmMul, rmNearest)))));
          J.Branch(jcNe, jw64, M(@FMath[vrmMul]), JT0, Fallback);
          J.Call(@PS2SelectMaddRange, [JS0, JImm(Inputs), M(@FAccMath[False])]);
          J.Move(jw64, JT1, JImm(Int64(NativeUInt(PS2MaddRangeNative))));
          J.Branch(jcNe, jw64, JT0, JT1, Fallback);
          var Accepted := J.NewLabel;
          if Parallel.Groups <> 0 then
          begin
            var ScalarRegion := Fallback;
            if Mixed.Count >= 8 then
              ScalarRegion := J.NewLabel;
            J.Call(@PS2MaddParallelRegionRun, [JS0, JAddr(jrSelf, M(@S.ACC).Disp), JImm(Int64(NativeUInt(ParallelPlan)))]);
            J.Branch(jcEq, jw32, JT0, JImm(-1), ScalarRegion);
            J.Jump(Accepted);
            if Mixed.Count >= 8 then
              J.Bind(ScalarRegion);
          end;
          if Mixed.Count >= 8 then
          begin
            J.Call(@PS2MaddRegionRun, [JS0, JAddr(jrSelf, M(@S.ACC).Disp), JImm(Int64(NativeUInt(RegionPlan))),
              JImm(Int64(NativeUInt(@FBlockMap.MaddRegionScratch[0])))]);
            J.Branch(jcEq, jw32, JT0, JImm(-1), Fallback);
          end;
          J.Bind(Accepted);
          if SkippedRanges <> 0 then
          begin
            J.Move(jw64, JT1, JImm(Int64(NativeUInt(PS2MaddRangeNative))));
            J.Move(jw64, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeMadd))), JT1);
            J.Move(jw64, JT1, JImm(Int64(NativeUInt(PS2MaddRangeCachedNative))));
            J.Move(jw64, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeMaddCached))), JT1);
          end;
          J.Alu(jaOr, jw32, M(@FJitLazyMAC), JT0);
          J.Jump(MixedDone);
          J.Bind(Fallback);
        end;
      end;
      if (I >= MixedPast) and (I >= MaddPast) and (I >= StagedPast) and RangeMadds[I] and (I < Block.PairCount - 3) and not Needed[Events] then
      begin
        var First: UInt64 := 0;
        var Rest: UInt64 := 0;
        var Terms := 0;
        var Lane := P.Upper and 3;
        for var K := I to Min(I + 7, Block.PairCount - 4) do
        begin
          var Term := PairAt((Block.PC + Cardinal(K) * 8) and FCodeMask, K);
          var U := Term.Upper;
          if not RangeMadds[K] or not Term.SetsFlags or Needed[Events + Terms]
            or ((K <> I) and (RangeStarts[K] <> 0)) or (Term.Lower <> $8000033C)
            or (U shr 25 <> 0) or (((U shr 21) and 15) <> 15) or ((U and $3F) < $3C)
            or not ((((U shr 4) and $7C) or (U and 3)) in [$08..$0B]) or ((U and 3) <> Lane) then
            Break;
          var Index := UInt64((U shr 11) and 31) or (UInt64((U shr 16) and 31) shl 5);
          if Terms < 6 then
            First := First or (Index shl (Terms * 10))
          else if Terms = 6 then
          begin
            First := First or ((Index and 15) shl 60);
            Rest := Index shr 4;
          end
          else
            Rest := Rest or (Index shl 6);
          Inc(Terms);
        end;
        if Terms >= 3 then
        begin
          Rest := Rest or (UInt64(Lane) shl 56) or (UInt64(Terms) shl 60);
          MaddPast := I + Terms;
          MaddDone := J.NewLabel;
          var Fallback := J.NewLabel;
          // Flush the kept VFs before the compound helper reads memory.
          // Both routes start/end with the same compiler cache mapping.
          KeepStart(0);
          J.Move(jw64, JT0, JImm(Int64(NativeUInt(PS2MaddRangeNative))));
          J.Branch(jcNe, jw64, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeMadd))), JT0, Fallback);
          J.Call(@PS2MaddRangeRun, [JS0, JAddr(jrSelf, M(@S.ACC).Disp), JImm(Int64(First)), JImm(Int64(Rest))]);
          J.Branch(jcEq, jw32, JT0, JImm(-1), Fallback);
          J.Alu(jaOr, jw32, M(@FJitLazyMAC), JT0);
          J.Jump(MaddDone);
          J.Bind(Fallback);
        end;
      end;
      if CarryEnabled and (I >= MixedPast) and (I >= MaddPast) and (I >= StagedPast) and (I < Block.PairCount - 10) then
      begin
        var Numerical: TPS2VUMixedNumericalRegion;
        if PlanMixedNumerical(I, Events, Needed, Numerical) then
        begin
          var NumericalPlan := FBlockMap.KeepNumericalRegion(Numerical);
          MixedPast := I + Numerical.PairCount;
          MixedDone := J.NewLabel;
          var Fallback := J.NewLabel;
          KeepStart(0);
          J.Call(@TPS2VUCore.PrepareMixedNumerical, [JSelf, JImm(Int64(NativeUInt(NumericalPlan)))]);
          J.Branch(jcEq, jw32, JT0, JImm(-1), Fallback);
          J.Alu(jaOr, jw32, M(@FJitLazyMAC), JT0);
          J.Jump(MixedDone);
          J.Bind(Fallback);
        end;
      end;
      FBlockMap.RangeMadd := RangeMadds[I];
      if StageKinds[I] = smNone then
        FBlockMap.DynamicMaddMask := DynamicMasks[I] and BodyDynamic
      else
        FBlockMap.DynamicMaddMask := 0;
      var Missing := FBlockMap.DynamicMaddMask and not RangeKnown;
      if Missing <> 0 then
      begin
        if CarryEnabled then
          Missing := RangeUses[I] and not RangeKnown;
        // The range leaf preserves all kept slots. Only its actual inputs
        // need to be visible in the canonical register file.
        KeepFlush(Missing);
        J.Call(@PS2MaddRangeValidMask, [JS0, JImm(Missing), M(@FAccMath[False])]);
        var Valid := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeValid)));
        J.Alu(jaAnd, jw32, Valid, JImm(Integer(not Missing)));
        J.Alu(jaOr, jw32, Valid, JT0);
        RangeKnown := RangeKnown or Missing;
      end;
      // A compound region's fallback and accepted edge converge with
      // a fresh, clean cache, including the accumulated ACC.
      FKeepWriteBack := WriteBack and (I >= MixedPast) and (I >= MaddPast) and (StageKinds[I] = smNone);
      if LocalTarget and (I = Block.PairCount - 2) then
      begin
        if DirectTarget then
          FEmitBranchTarget := vbtDirect
        else
          FEmitBranchTarget := vbtLocal;
      end;
      FEmitPrepared := I < PreparedPast;
      FEmitStageKind := StageKinds[I];
      FEmitStageQuotient := StageQuotients[I];
      if FEmitStageKind <> smNone then
        FEmitStageGroup := StageGroups[I];
      if I < StreamPast then
        FBlockMap.EmitTransfer := Transfers[I]
      else if I < TransferPast then
      begin
        if I = TransferFirst then
          FBlockMap.EmitTransfer.Kept := vpiFirst
        else if I = TransferPast - 1 then
          FBlockMap.EmitTransfer.Kept := vpiLast
        else
          FBlockMap.EmitTransfer.Kept := vpiMiddle;
      end;
      if (I >= LowerPast) and (Region = nil) and (Loop = nil) and (FIndex = 1) and FVectorMemorySafe
        and J.Has(jrS4) and ((I >= TransferPast) or (I = TransferFirst)) and (I >= MixedPast) and (I >= MaddPast) and (I >= StagedPast)
        and (StageKinds[I] = smNone) and (I < Block.PairCount - 5) and (P.Upper = $000002FF) then
      begin
        if I = TransferFirst then
          LowerPast := EmitLoadSpan(I, TransferPast)
        else if PS2VectorAVX512 and CanIndexedQuadword($F) and ((P.Lower and $FFE00000) = $01E00000) then
          LowerPast := EmitLoadSpan(I)
        else
          LowerPast := EmitIntegerSpan(I);
      end;
      var FusedLower := I < LowerPast;
      var AddressReg := jrT3;
      if CacheReads then
        AddressReg := PlanFieldRead(P^, ReuseAddress);
      if not FusedLower then
        EmitPair(P^, ReuseAddress, AddressReg);
      FBlockMap.EmitTransfer := Default(TPS2VUTransfer);
      FBlockMap.DynamicMaddMask := 0;
      FBlockMap.RangeMadd := False;
      FEmitStickyPoll := False;
      FEmitLazyFlags := False;
      FEmitMACSrc := -1;
      FEmitStatusSrc := -1;
      FEmitClipSrc := -1;
      FEmitClipSlot := -1;
      FForwardVF := 0;
      if not FusedLower and (FIndex = 1) and not PS2VectorAVX512 and FEmitVectorResult and (FKeepCount >= 3) and (I + 1 < Block.PairCount) and
        ((Region = nil) or (I + 1 <> Region.Split)) then
        FReplaceVF := ForwardTarget(PairAt(NextPC(PC, I + 1), I + 1));
      if not FusedLower then
        EmitCommit(P^);
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
      if FEmitRZ and (I = TruncEnd) then
      begin
        J.Call(@EndRZ, [JAddr(jrSelf, M(@FSavedControl).Disp)]);
        FEmitRZ := False;
      end;
{$ENDIF}
      FReplaceVF := 0;
      FEmitBranchVI := 0;
      FEmitBranchTarget := vbtPending;
      FEmitPrepared := False;
      FEmitStageKind := smNone;
      FEmitStageQuotient := 0;
      if CarryEnabled then
      begin
        var Written := WrittenVF(P^);
        RangeKnown := RangeKnown and not Written;
        WrittenSoFar := WrittenSoFar or Written;
      end;
      if (MaddPast = I + 1) and (MaddPast <> 0) then
      begin
        J.Bind(MaddDone);
        RangeKnown := LiveIn and not WrittenSoFar;
        KeepStart(J.VectorKeepCount);
      end;
      if (MixedPast = I + 1) and (MixedPast <> 0) then
      begin
        J.Bind(MixedDone);
        RangeKnown := LiveIn and not WrittenSoFar;
        KeepStart(J.VectorKeepCount);
      end;
      if StageKinds[I] = smResult then
        KeepStart(J.VectorKeepCount);
      if P.SetsFlags and not Needed[Events] then
        Inc(Events)
      else if P.SetsFlags and DirectFlags then
      begin
        StoreFinalEvent(Events);
        Inc(Events);
      end
      else if P.SetsFlags then
      begin
        J.Move(jw32, JT0, M(@S.MAC));
        J.Move(jw32, M(@FJitEvents[Events].MAC), JT0);
        J.Move(jw32, JT0, M(@S.Status));
        J.Move(jw32, M(@FJitEvents[Events].Status), JT0);
        if Generic or (not WholeQueueKnown and (Events < PrefixCount)) then
        begin
          J.Move(jw64, JT0, JS1);
          J.Alu(jaAdd, jw64, JT0, JImm(Plan.Issue[I] + 4));
          J.Move(jw64, M(@FJitEvents[Events].Ready), JT0);
        end;
        Inc(Events);
      end;
      if (Region <> nil) and (I = Region.Split - 1) then
      begin
        StoreReady(Region.Head, Region.Head.Issue[I], 0);
        J.Move(jw32, M(@S.TPC), JImm(Region.Target));
      end;
      PC := NextPC(PC, I + 1);
    end;
    if CarryEnabled and (BodyWritten <> 0) then
      J.Alu(jaAnd, jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).CarryKnown))), JImm(Integer(not BodyWritten)));
    FEmitPC := -1;
    KeepStart(0);
    // (Nothing left: the last event is worked out.)
    EmitLazyFlush;
    KickProgress(Plan.Issue[Block.PairCount - 1]);
    ProfileMark('fast-output');
    // Ready times of results still in the pipeline after the run. One issued
    // three cycles before the last pair or earlier is ready after it, and so
    // is what its field held before (ready three cycles into the run, see
    // SerializeState): that write would change nothing.
    // (-1: not written at all.)
    if Region = nil then
      StoreReady(Plan, LastCycle, 0)
    else
      StoreReady(Region.Tail, Region.Tail.Issue[Block.PairCount - Region.Split - 1], Plan.Issue[Region.Split - 1] + 1);
    var Delayed, Landed: TJitLabel;
    var CheckDelays := Passive and (QBase < 0) and (PBase < 0)
      and (NativeInt(@S.PDelay) = NativeInt(@S.QDelay) + SizeOf(S.QDelay));
    if CheckDelays then
    begin
      // Neither divider issued here. Check both incoming delays at once.
      Delayed := J.NewLabel;
      Landed := J.NewLabel;
      J.Branch(jcNe, jw64, M(@S.QDelay), JImm(0), Delayed);
      J.Bind(Landed);
    end
    else
    begin
      LandQ(LastCycle - QBase, True);
      Land(@S.PDelay, @S.PendingP, @S.P, LastCycle - PBase, True);
    end;
    ProfileMark('fast-replay-flags');
    var Drain, Resume: TJitLabel;
    if Passive then
    begin
      // Neither queue gains an event. Keep even the stale slots.
      Drain := J.NewLabel;
      Resume := J.NewLabel;
      J.Move(jw32, JT0, M(@S.FlagQCount));
      J.Alu(jaOr, jw32, JT0, M(@S.ClipQCount));
      J.BranchTest(jcNe, jw32, JT0, JT0, Drain);
      if not ClipKnown then
        Copy32(M(@FClipVisible).Disp, M(@S.ClipBase).Disp);
      J.Bind(Resume);
    end
    else if DirectFlags then
      FinishDirectFlags(LastCycle, ClipKnown)
    else
      ReplayQueues(FlagQ, ClipQ, FlagEmpty, ClipEmpty, Fixed, Generic, WholeQueueKnown, LastCycle, ClipEvents);

    J.Alu(jaAdd, jw64, JS1, JImm(LastCycle + 1));
    J.Move(jw64, M(@S.Cycles), JS1);
    J.Alu(jaAdd, jw64, M(@Executed), JImm(Block.PairCount));
    J.Alu(jaAdd, jw64, M(@FJitFastPairs), JImm(Block.PairCount));
    // Keep the new count live through PC selection for the next budget
    // check. Loop helpers can retire more pairs and need a fresh count.
    var ForwardCount := (FIndex = 1) and (Loop = nil) and (Region = nil) and FVectorMemorySafe;
    if ForwardCount then
    begin
      J.Move(jw32, JT5, Count);
      J.Alu(jaAdd, jw32, JT5, JImm(Block.PairCount));
      J.Move(jw32, Count, JT5);
    end
    else
      J.Alu(jaAdd, jw32, Count, JImm(Block.PairCount));
    if CarryEnabled and (Loop <> nil) and (Loop.BodyCount > 2) then
    begin
      var Body := (Block.PC - Loop.HeadPC) div (PS2VUPlanPairs * 8);
      J.Alu(jaOr, jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).LoopBodyMask))), JImm(Cardinal(1) shl Body));
    end;
    if CarryEnabled and (Loop <> nil) and (Block.PC = Loop.TailPC) then
    begin
      J.Move(jw32, JT0, Count);
      J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).LoopTailCount))), JT0);
      J.Move(jw64, JT0, JImm(Int64(NativeUInt(Loop))));
      J.Move(jw64, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).LoopTailPlan))), JT0);
    end;
    if DirectTarget then
    begin
      if (BranchOp shr 25) in [$20, $21] then
        J.Move(jw32, JT0, JImm((Integer(PC) + (SignExt11(BranchOp) - 1) * 8) and Integer(FCodeMask)))
      else
        J.Move(jw32, JT0, M(@S.BranchTarget));
    end
    else if LocalTarget then
      J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Target))))
    else
      J.Move(jw32, JT0, JImm(PC));
    if DelayedPC and not LocalTarget then
    begin
      var Sequential := J.NewLabel;
      J.Move(jw8, JT1, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Branching))));
      J.Branch(jcEq, jw32, JT1, JImm(0), Sequential);
      J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Target))));
      J.Bind(Sequential);
    end;
    J.Move(jw32, M(@S.TPC), JT0);
    var Ending := (Block.Words[(Block.PairCount - 2) * 2 + 1] and $40000000) <> 0;
    J.Move(jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Ending))), JImm(Ord(Ending)));
    if Ending then
    begin
      J.Move(jw8, M(@S.Running), JImm(0));
      J.Move(jw8, M(@S.EndPending), JImm(0));
    end
    else if (Block.Words[(Block.PairCount - 1) * 2 + 1] and $40000000) <> 0 then
      J.Move(jw8, M(@S.EndPending), JImm(1));
    if CarryEnabled and (Loop <> nil) and (Block.PC = Loop.TailPC) then
    begin
      var NoFinal := J.NewLabel;
      J.Move(jw64, JT1, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).FinalMemoPlan))));
      J.BranchTest(jcEq, jw64, JT1, JT1, NoFinal);
      J.Move(jw32, JT1, Count);
      J.Branch(jcNe, jw32, JT1, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).FinalEndCount))), NoFinal);
      J.Call(@TPS2VUCore.CompleteFinalMemo, [JSelf, JCtx, JImm(Int64(NativeUInt(Loop)))]);
      J.Move(jw32, JT0, M(@S.TPC));
      J.Bind(NoFinal);
    end;
    if SelfLoop then
    begin
      // Round again: back to the start (T0: TPC), the whole run within the
      // budget and before its trace window, no kick in progress.
      J.Branch(jcNe, jw32, JT0, JImm(Block.PC), Chain);
      if ForwardCount then
        J.Move(jw32, JT1, JT5)
      else
        J.Move(jw32, JT1, Count);
      J.Alu(jaAdd, jw32, JT1, JImm(Block.PairCount + 64));
      J.Branch(jcGt, jw32, JT1, Limit, Chain);
      J.Move(jw8, JT1, M(@FKickPending));
      J.Branch(jcNe, jw32, JT1, JImm(0), Chain);
      Inc(FJitSelfLoops);
      J.Alu(jaAdd, jw64, M(@FJitLoopTurns), JImm(1));
      if Loop <> nil then
        J.Move(jw64, JS1, M(@S.Cycles));
      J.Jump(BodyStart);
    end;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    // Fall through into the dispatch site before the cold kick and
    // validation paths. Alternate bodies share the first body's exit.
    if FastExit <> nil then
    begin
      J.Bind(Chain);
      EmitFastSuccessor(Block, FastExit.Pending, False, FastExit.Chain, FastExit.Done);
      FastExit := nil;
    end
    else
{$ENDIF}
      J.Jump(Chain);
    if CheckDelays then
    begin
      J.Bind(Delayed);
      LandQ(LastCycle + 1, True);
      Land(@S.PDelay, @S.PendingP, @S.P, LastCycle + 1, True);
      J.Jump(Landed);
    end;
    if Passive then
    begin
      // No pair observes either queue. Drain to the last issue, not the
      // following cycle, so an event due on the next pair stays pending.
      J.Bind(Drain);
      J.Move(jw64, JT5, JS1);
      J.Alu(jaAdd, jw64, JT5, JImm(LastCycle));
      J.Call(@TPS2VUCore.FinishFastFlags, [JSelf, JImm(0), JT5, JT5]);
      J.Jump(Resume);
    end;
    for var K := 0 to KickCount - 1 do
      EmitPendingKick(KickSites[K]);
  end;

begin
  J := FJit;
  ProfileMark('fast-entry');
  var Count := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count)));
  var Limit := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Limit)));
  // The whole block within the budget. A run's last 64 pairs are recorded
  // in LoopTrace: the block's pairs all (below) or none of them, else the
  // general path records them pair by pair.
  J.Move(jw32, JT0, Limit);
  J.Alu(jaSub, jw32, JT0, Count);
  J.Branch(jcLt, jw32, JT0, JImm(Block.PairCount), Slow);
  var WholeTrace := J.NewLabel;
  J.Branch(jcLe, jw32, JT0, JImm(64), WholeTrace);
  J.Branch(jcLt, jw32, JT0, JImm(64 + Block.PairCount), Slow);
  J.Bind(WholeTrace);
  J.Branch(jcNe, jw64, M(@FFastGate), JImm(0), Slow);
  // Running, no branch or end pending (adjacent bytes: one look).
  if (NativeInt(@S.BranchPending) = NativeInt(@S.Running) + 1)
    and (NativeInt(@S.EndPending) = NativeInt(@S.Running) + 2) then
  begin
    J.Move(jw32, JT0, M(@S.Running));
    J.Alu(jaAnd, jw32, JT0, JImm($FFFFFF));
    J.Branch(jcNe, jw32, JT0, JImm(1), Slow);
  end
  else
  begin
    J.Move(jw8, JT0, M(@S.Running));
    J.Branch(jcEq, jw32, JT0, JImm(0), Slow);
    J.Move(jw8, JT0, M(@S.BranchPending));
    J.Branch(jcNe, jw32, JT0, JImm(0), Slow);
    J.Move(jw8, JT0, M(@S.EndPending));
    J.Branch(jcNe, jw32, JT0, JImm(0), Slow);
  end;
  // (A kick in progress takes its quadwords as the general path does, see
  // KickProgress.)
  J.Move(jw32, JT0, M(@S.TPC));
  J.Alu(jaAnd, jw32, JT0, JImm(FCodeMask));
  J.Branch(jcNe, jw32, JT0, JImm(Block.PC), Slow);
  J.Move(jw64, JS1, M(@S.Cycles));
  ProfileMark('fast-inputs');
  // A kick in progress must not complete inside the run (its callback may
  // change the code): its last quadword, or the next GIF tag that could
  // end it, is due after the last pair's issue.
  var KickOK := J.NewLabel;
  var KickEnd := J.NewLabel;
  var KickDue := J.NewLabel;
  var KickQuads := Integer((FDataMask + 1) div 16);
  J.Move(jw8, JT0, M(@FKickPending));
  J.Branch(jcEq, jw32, JT0, JImm(0), KickOK);
  // A console VIF run posts to PATH1 without changing VU code or state.
  // KickProgress still samples the packet before each local store.
  J.Branch(jcNe, jw8, M(@FPostOnly), JImm(0), KickOK);
  J.Move(jw32, JT0, M(@FKickEnd));
  J.Branch(jcGe, jw32, JT0, JImm(0), KickEnd);
  J.Move(jw32, JT0, M(@FKickNextTag));
  J.Alu(jaAdd, jw32, JT0, JImm(1));
  J.Bind(KickEnd);
  J.Alu(jaSub, jw32, JT0, JImm(1));
  J.Branch(jcLe, jw32, JT0, JImm(KickQuads - 1), KickDue);
  J.Move(jw32, JT0, JImm(KickQuads - 1));
  J.Bind(KickDue);
  J.Shift(jsShl, jw64, jrT0, 1);
  J.Alu(jaAdd, jw64, JT0, M(@FKickStart));
  J.Move(jw64, JT1, JS1);
  J.Alu(jaAdd, jw64, JT1, JImm(Plan.Issue[Block.PairCount - 1]));
  J.Branch(jcLe, jw64, JT0, JT1, Slow);
  J.Bind(KickOK);
  // Flag reads see the queues through the run as the compiler found them
  // on entry: such a run needs them so. Other runs check at their end
  // whether they were so (or empty), to leave them without a replay.
  var HasFlagReads := False;
  var PC := Block.PC;
  for var I := 0 to Block.PairCount - 1 do
  begin
    var P := PairAt(PC, I);
    if ((P.Upper and $80000000) = 0)
      and ((P.Lower and $80000000) = 0)
      and ((P.Lower shr 25) in [$10..$14, $16..$18, $1A..$1C]) then
      HasFlagReads := True;
    PC := NextPC(PC, I + 1);
  end;
  var FlagSeen, ClipSeen, FlagHint, ClipHint: TPS2VUQueueSim;
  Observed(FlagSeen, False);
  Observed(ClipSeen, True);
  // Other incoming queues met here before (NoteQueues): a second version.
  var Hint := FPairs[Block.PC shr 3].QueueHint;
  FromMask(FlagHint, Hint and 15, False);
  FromMask(ClipHint, (Hint shr 4) and 15, True);
  var HaveHint :=
    HasFlagReads
    and ((Hint and $100) <> 0)
    and FlagSeen.Valid
    and ClipSeen.Valid
    and not (SameQueue(FlagHint, FlagSeen) and SameQueue(ClipHint, ClipSeen));
  var Other: TJitLabel := -1;
  var FlagBody: TJitLabel := -1;
  if HasFlagReads then
  begin
    if not (FlagSeen.Valid and ClipSeen.Valid) then
    begin
      J.Jump(Slow);
      Exit;
    end;
    // A checked link must still select the exact incoming flag shape.
    if FastExit <> nil then
      FastExit.Inputs := J.Here;
    var Known := J.NewLabel;
    Other := J.NewLabel;
    FlagBody := J.NewLabel;
    CheckQueue(FlagSeen, False, Other);
    CheckQueue(ClipSeen, True, Other);
    J.Jump(Known);
    J.Bind(Other);
    if HaveHint then
    begin
      var Miss := J.NewLabel;
      CheckQueue(FlagHint, False, Miss);
      CheckQueue(ClipHint, True, Miss);
      J.Jump(Known);
      J.Bind(Miss);
    end;
    // Others: noted once (this version is dropped, its successor takes
    // both), then the general path.
    // The exact incoming-queue checks above already prove shape on a hit.
    // Only a miss needs the general shape validation before it is noted.
    QueueShape(@S.FlagQCount, @S.FlagQReady[0]);
    QueueShape(@S.ClipQCount, @S.ClipQReady[0]);
    if (Hint and $100) = 0 then
    begin
      J.Call(
        @TPS2VUCore.NoteQueues,
        [JSelf, JImm(Block.PC), JImm(QueueMask(FlagSeen) or (QueueMask(ClipSeen) shl 4)), JImm(FBlockCount)]
      );
      J.Jump(Stale);
    end
    else
      J.Jump(Stall);
    J.Bind(Known);
  end
  else
  begin
    QueueShape(@S.FlagQCount, @S.FlagQReady[0]);
    QueueShape(@S.ClipQCount, @S.ClipQReady[0]);
    if FastExit <> nil then
      FastExit.Inputs := J.Here;
  end;
  // All external dependencies are first read at cycle 0, 1 or 2. Work out
  // those deadlines once rather than reloading/adding the same cycle for
  // every field. No call runs between here and the last dependency check.
  var NeedCycle1 := False;
  var NeedCycle2 := False;
  for var R := 1 to 31 do
    for var K := 0 to 3 do
    begin
      NeedCycle1 := NeedCycle1 or (Plan.ReadAt[R, K] = 1);
      NeedCycle2 := NeedCycle2 or (Plan.ReadAt[R, K] = 2);
    end;
  if NeedCycle1 then
  begin
    J.Move(jw64, JT4, JS1);
    J.Alu(jaAdd, jw64, JT4, JImm(1));
  end;
  if NeedCycle2 then
  begin
    J.Move(jw64, JT5, JS1);
    J.Alu(jaAdd, jw64, JT5, JImm(2));
  end;
  for var R := 1 to 31 do
  begin
    // A register whose latest result is ready by its first read needs no
    // look at its fields (FReadyAny is the latest of them). Every result
    // already issued is ready three cycles in (see SerializeState): only
    // the first reads before need a look.
    var First := -1;
    var Fields := 0;
    for var K := 0 to 3 do
      if (Plan.ReadAt[R, K] >= 0) and (Plan.ReadAt[R, K] < 3) then
      begin
        Inc(Fields);
        if (First < 0) or (Plan.ReadAt[R, K] < First) then
          First := Plan.ReadAt[R, K];
      end;
    if First < 0 then
      Continue;
    var Ready := J.NewLabel;
    if Fields > 1 then
    begin
      J.Branch(jcLe, jw64, M(@FReadyAny[R]), InputDeadline(First), Ready);
    end;
    for var K := 0 to 3 do
      if (Plan.ReadAt[R, K] >= 0) and (Plan.ReadAt[R, K] < 3) then
      begin
        J.Branch(jcGt, jw64, M(@FReady[R, K]), InputDeadline(Plan.ReadAt[R, K]), Stall);
      end;
    J.Bind(Ready);
  end;
  ProfileMark('fast-code-guards');
  // The pairs as compiled, looked at only when code memory changed since
  // they were found so (this block's generation slot, FBlockGens).
  var CodeKnown := J.NewLabel;
  if Length(FBlockGens) = 0 then
    SetLength(FBlockGens, PS2VUMaxBlocks * 4);
  var GenIndex := FBlockCount;
  // VU0 has no diamond regions. Give its prefix a separate generation
  // slot so validating it cannot certify a changed tail.
  if Prefix then
    Inc(GenIndex, PS2VUMaxBlocks);
  if Poll <> nil then
    Inc(GenIndex, 2 * PS2VUMaxBlocks);
  if Region <> nil then
    Inc(GenIndex, PS2VUMaxBlocks * (1 + Region.Arm));
  FBlockGens[GenIndex] := FCodeGen;
  J.Move(jw64, JT1, M(@FBlockGens));
  var GenSlot := JMem(jrT1, GenIndex * 4);
  J.Move(jw32, JT0, M(@FCodeGen));
  var ValidateCode := J.NewLabel;
  J.Branch(jcNe, jw32, JT0, GenSlot, ValidateCode);
  J.Bind(CodeKnown);
  var WriteTrace := J.NewLabel;
  var NoTrace := J.NewLabel;
  // The next guaranteed wait replaces the entire trace suffix.
  if Poll = nil then
  begin
    J.Move(jw32, JT0, Count);
    J.Alu(jaSub, jw32, JT0, Limit);
    J.Branch(jcGe, jw32, JT0, JImm(-64), WriteTrace);
  end;
  J.Bind(NoTrace);
  PlanMaddRanges;
  PlanDynamicRanges;
  if (Region = nil) and not HasFlagReads then
    FBlockMap.EmitFastEntry := J.Here;
  // (Flag reads: for the queues found on entry, else the general path.)
  if HasFlagReads and HaveHint then
  begin
    var Second := J.NewLabel;
    CheckQueue(FlagSeen, False, Second);
    CheckQueue(ClipSeen, True, Second);
    J.Bind(FlagBody);
    EmitBody(FlagSeen, ClipSeen, True);
    J.Bind(Second);
    EmitBody(FlagHint, ClipHint, True);
  end
  else
  begin
    // A caller can retire the entire flag queue only for the final
    // scheduled block. A short budget or any other entry stays ordinary.
    if (FIndex = 0) and FVectorMemorySafe and not Prefix and not HasFlagReads
      and (Region = nil) and (Loop = nil) and (Block.PairCount >= 8) and (Block.PairCount <= 32)
      and ((Block.Words[(Block.PairCount - 2) * 2] and $FFF0F800) = $50000000) then
    begin
      var Ordinary := J.NewLabel;
      J.Branch(jcEq, jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).DrainPoll))), JImm(0), Ordinary);
      J.Move(jw32, JT0, Limit);
      J.Alu(jaSub, jw32, JT0, Count);
      J.Branch(jcNe, jw32, JT0, JImm(Block.PairCount), Ordinary);
      J.Branch(jcNe, jw32, M(@S.ClipQCount), JImm(0), Ordinary);
      J.Branch(jcBelow, jw8, M(@S.Status), JImm($C0), Ordinary);
      StageFallback := -1;
      FBlockMap.PollMadd := Poll <> nil;
      try
        EmitBody(FlagSeen, ClipSeen, False, False, True);
      finally
        FBlockMap.PollMadd := False;
      end;
      J.Bind(Ordinary);
    end;
    if Poll <> nil then
      J.Jump(Slow)
    else
    begin
      StageFallback := -1;
      if HasFlagReads then
        J.Bind(FlagBody);
      EmitBody(FlagSeen, ClipSeen, HasFlagReads);
      if StageFallback >= 0 then
        EmitBody(FlagSeen, ClipSeen, HasFlagReads, True);
    end;
  end;

  // EmitBody always jumps to the successor. Keep the per-pair code checks
  // and trace stores out of the usual path through a scheduled block.
  J.Bind(ValidateCode);
  J.Move(jw64, JT2, M(@FCode));
  PC := Block.PC;
  for var I := 0 to Block.PairCount - 1 do
  begin
    // Both words at once (lower, then upper). (A scheduled run takes all it
    // knows of its pairs from when it was compiled, not their decoded
    // metadata, which the general path checks for itself.)
    J.Move(jw64, JT3, JImm(Int64(UInt64(Block.Words[I * 2]) or (UInt64(Block.Words[I * 2 + 1]) shl 32))));
    J.Branch(jcNe, jw64, JMem(jrT2, Integer(PC)), JT3, Stale);
    PC := NextPC(PC, I + 1);
  end;
  J.Move(jw32, GenSlot, JT0);
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if (Region = nil) and (FIndex = 1) then
  begin
    // Another version at this PC may have been published since this
    // block was compiled. Never certify it with the current block's words.
    var Entry: PPS2VUFastEntry := @FBlockMap.FastEntries[Block.PC shr 3];
    J.Move(jw64, JT1, JImm(Int64(NativeUInt(Entry))));
    J.LoadLow16(jrT2, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).Generation))));
    J.Branch(jcNe, jw32, JT2, JImm(GenIndex), CodeKnown);
    J.Move(jw32, JMem(jrT1, Integer(NativeUInt(@PPS2VUFastEntry(nil).CodeGen))), JT0);
  end;
{$ENDIF}
  J.Jump(CodeKnown);
  J.Bind(WriteTrace);
  J.Alu(jaAdd, jw32, JT0, JImm(64));
  J.Shift(jsShl, jw64, jrT0, 2);
  J.Alu(jaAdd, jw64, JT0, JSelf);
  PC := Block.PC;
  for var I := 0 to Block.PairCount - 1 do
  begin
    J.Move(jw32, JMem(jrT0, M(@LoopTrace[0]).Disp + I * 4), JImm(PC));
    PC := NextPC(PC, I + 1);
  end;
  J.Jump(NoTrace);
  if (Region = nil) and (FIndex = 1) and HasFlagReads then
  begin
    // The predecessor proved the code, budget and VF deadlines, but
    // flag reads also require the exact incoming queues. A miss rejoins
    // the ordinary second-shape check and hint recording path.
    FBlockMap.EmitFastEntry := J.Here;
    CheckQueue(FlagSeen, False, Other);
    CheckQueue(ClipSeen, True, Other);
    J.Jump(FlagBody);
  end;
end;

// Compile-time selection of the upper arithmetic. The exact PS2 SIMD
// routines are shared with the interpreter, not the opcode decoder.
function TPS2VUCore.EmitUpper(Op: Cardinal): Boolean;
begin
  if FAllowVectorResult then
  begin
    if (FIndex = 1) and ((Op and $3F) >= $3C) then
    begin
      var Special := ((Op shr 4) and $7C) or (Op and 3);
      if Special in [$10..$17] then
      begin
        var Native, Model, Params: Pointer;
        if PS2RegisterFixed(Special, Native, Model, Params) then
        begin
          EmitLoadVF(jv0, Integer((Op shr 11) and 31));
          FJit.VectorCall(Native, Model, JImm(Int64(NativeUInt(Params))));
          FEmitVectorResult := True;
          Inc(FJitVectorOps);
          Exit(True);
        end;
      end;
    end;
    if EmitRegisterSelect(Op) then
    begin
      FEmitVectorResult := True;
      Exit(True);
    end;
    if EmitRegisterUpper(Op) then
    begin
      FEmitVectorResult := True;
      Exit(True);
    end;
  end;
  Result := EmitScalarUpper(Op);
end;

function TPS2VUCore.EmitRegisterSelect(Op: Cardinal): Boolean;
begin
  Result := False;
  var F := Op and $3F;
  var Maximum := F in [$10..$13, $1D, $2B];
  if not Maximum and not (F in [$14..$17, $1F, $2F]) then
    Exit;
  var Routine := PS2RegisterSelectNative(Maximum);
  if Routine = nil then
    Exit;
  var J := FJit;
  EmitLoadVF(jv0, Integer((Op shr 11) and 31));
  if F <= $17 then
  begin
    EmitLoadVF(jv1, Integer((Op shr 16) and 31));
    J.VectorShuffle(jv1, jv1, Byte((F and 3) * $55));
  end
  else if F in [$1D, $1F] then
    J.VectorBroadcast(jv1, JMem(jrSelf, Integer(NativeInt(@S.I) - NativeInt(Self))))
  else
    EmitLoadVF(jv1, Integer((Op shr 16) and 31));
  J.VectorCall(Routine, PS2RegisterSelectModel(Maximum), JImm(0));
  // Select instructions do not set MAC/status. The existing pair/commit
  // machinery supplies masks and upper-over-lower precedence unchanged.
  Inc(FJitVectorOps);
  Result := True;
end;

function TPS2VUCore.EmitRegisterUpper(Op: Cardinal): Boolean;
type
  TKind = (rkAdd, rkSub, rkMul, rkMadd, rkMsub, rkOpMula, rkOpMsub);
var
  Kind: TKind;
begin
  Result := False;
  var F := Op and $3F;
  var Acc := F >= $3C;
  if Acc then
    F := ((Op shr 4) and $7C) or (Op and 3);
  case F of
    $00..$03, $20, $22, $28:
      Kind := rkAdd;
    $04..$07, $24, $26, $2C:
      Kind := rkSub;
    $08..$0B, $21, $23, $29:
      Kind := rkMadd;
    $0C..$0F, $25, $27, $2D:
      Kind := rkMsub;
    $18..$1C, $1E, $2A:
      Kind := rkMul;
    $2E:
      if Acc then
        Kind := rkOpMula
      else
        Kind := rkOpMsub;
  else
    Exit;
  end;
  var J := FJit;
  var Fs := Integer((Op shr 11) and 31);
  var Ft := Integer((Op shr 16) and 31);
  var Mask := (Op shr 21) and 15;
  var StagedDone: TJitLabel := -1;
  var StagedFlags := (FEmitStageKind = smResult) and not FEmitLazyFlags;
  var VertexFlags := FEmitStageKind in [smNumerical, smFlagsOnly];
  if FEmitStageKind <> smNone then
  begin
    var Original := J.NewLabel;
    StagedDone := J.NewLabel;
    if VertexFlags then
    begin
      var Vertex := jrT1;
      if FBlockMap.EmitTransfer.VertexBase then
        Vertex := jrT6
      else
        J.Move(jw64, JT1, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).StagedVertex))));
      if not FEmitPrepared then
        J.BranchTest(jcEq, jw64, JT1, JT1, Original);
      if FEmitStageKind <> smFlagsOnly then
        J.VectorLoad(jv0, JMem(Vertex, FEmitStageGroup * SizeOf(TPS2Reg128)));
      if FBlockMap.EmitTransfer.GroupFlags then
      begin
        Inc(FJitVectorOps);
        Exit(True);
      end;
      var FlagOffset := Integer(NativeInt(@FBlockMap.StagedVertexFlags[0]) - NativeInt(@FBlockMap.StagedVertex[0]))
        + FEmitStageGroup * SizeOf(Cardinal);
      var Lanes := Mask;
      if FEmitLazyFlags then
        Lanes := VectorLaneMask(Mask)
      else
        Inc(FlagOffset);
      J.Move(jw8, JT3, JMem(Vertex, FlagOffset));
      // The accepted range has no O/U; inactive fields never retire.
      if Mask <> 15 then
        J.Alu(jaAnd, jw32, JT3, JImm(Lanes or (Lanes shl 4)));
    end
    else
    begin
      if not FEmitPrepared then
        J.Branch(jcEq, jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).StagedMaddValid))), JImm(0), Original);
      // An intermediate ACC with no original observation needs neither a
      // numerical result nor a commit. The penultimate and final results
      // still retire through the original paired commit.
      if FEmitStageKind <> smIntermediate then
      begin
        var Value: PPS2Reg128;
        if FEmitStageKind = smAccumulator then
          Value := @FBlockMap.StagedMadd.Accumulators[FEmitStageGroup]
        else
          Value := @FBlockMap.StagedMadd.Results[FEmitStageGroup];
        J.VectorLoad(jv0, StageAddress(Value));
        if (FEmitStageKind = smResult) and not FBlockMap.EmitTransfer.GroupFlags then
        begin
          J.Move(jw32, JT0, StageAddress(@FBlockMap.StagedMadd.MAC[FEmitStageGroup]));
          J.Alu(jaOr, jw32, JMem(jrSelf, Integer(NativeInt(@FJitLazyMAC) - NativeInt(Self))), JT0);
          if StagedFlags then
            J.Move(jw32, JT0, JImm(0)); // exact staged range has no O/U
        end;
      end;
    end;
    if FEmitPrepared then
    begin
      if VertexFlags then
        EmitRegisterMAC
      else
      begin
        // The matrix contributed its sticky flags as a group. The
        // skipped arithmetic would have left a deferred event here.
        FLazyPending := True;
        if StagedFlags then
          EmitRegisterFlags(Mask, -1);
      end;
      Inc(FJitVectorOps);
      Exit(True);
    end;
    J.Jump(StagedDone);
    J.Bind(Original);
  end;
  EmitLoadVF(jv0, Fs);
  if Kind in [rkOpMula, rkOpMsub] then
  begin
    // The outer product's operands as EmitScalarUpper builds them: Fs.yzx
    // times Ft.zxy, w zero in both (it is not written: x, y and z only).
    J.VectorShuffle(jv0, jv0, $C9);
    EmitLoadVF(jv1, Ft);
    J.VectorShuffle(jv1, jv1, $D2);
    J.VectorLoad(jv2, JMem(jrSelf, Integer(NativeInt(@FLanesXYZ) - NativeInt(Self))));
    J.VectorAlu(jvaAnd, jv0, jv2);
    J.VectorAlu(jvaAnd, jv1, jv2);
    Mask := Mask and $E;
  end
  else if F <= $1B then
  begin
    EmitLoadVF(jv1, Ft);
    J.VectorShuffle(jv1, jv1, Byte((Op and 3) * $55));
  end
  else if F in [$1C, $20, $21, $24, $25] then
    J.VectorBroadcast(jv1, JMem(jrSelf, Integer(NativeInt(@S.Q) - NativeInt(Self))))
  else if F in [$1E, $22, $23, $26, $27] then
    J.VectorBroadcast(jv1, JMem(jrSelf, Integer(NativeInt(@S.I) - NativeInt(Self))))
  else
    EmitLoadVF(jv1, Ft);
  if Kind = rkSub then
  begin
    J.Move(jw32, JT0, JImm($80000000));
    J.VectorBroadcast(jv2, JT0);
    J.VectorAlu(jvaXor, jv1, jv2);
  end;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if FBlockMap.PollMadd and (Kind = rkMadd) then
  begin
    // The auxiliary entry already requires native AVX-512. Keep ACC in
    // xmm2 and supply both original arithmetic routines for the fallback.
    EmitLoadVF(jv2, 32);
    J.CallAt(JMem(jrSelf, Integer(NativeInt(@FPollMadd) - NativeInt(Self))),
      [JAddr(jrSelf, Integer(NativeInt(@FMath[vrmAdd]) - NativeInt(Self)))]);
  end
  else
{$ENDIF}
  if (FIndex = 1) and (Kind in [rkMadd, rkMsub, rkOpMsub]) and PS2VectorAVX2 then
  begin
    var Subtract := Kind in [rkMsub, rkOpMsub];
    // The native cached helpers accept the exact same ACC in xmm2. The
    // original range/general choice and all slow rounding paths are shared.
    var CachedAcc := FKeepWriteBack and (FKeptSlot[32] >= 0);
    var Routine := JMem(jrSelf, Integer(NativeInt(@FAccMath[Subtract]) - NativeInt(Self)));
    var RangeRoutine := PS2MaddRangeNative;
    if CachedAcc then
    begin
      EmitLoadVF(jv2, 32);
      Routine := JMem(jrSelf, Integer(NativeInt(@FAccMathCached[Subtract]) - NativeInt(Self)));
      RangeRoutine := PS2MaddRangeCachedNative;
      if not Subtract and FBlockMap.RangeMadd then
        Routine := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeMaddCached)));
    end
    else
    begin
      KeepFlushRegister(32);
      if not Subtract and FBlockMap.RangeMadd then
        Routine := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeMadd)));
    end;
    var Context := JAddr(jrSelf, Integer(NativeInt(@S.ACC) - NativeInt(Self)));
    if FEmitRZ then
      J.VectorCall(PS2RegisterAccNative(Subtract, rmTruncate), PS2RegisterAccModel(Subtract), Context)
    else if not Subtract and (FBlockMap.DynamicMaddMask <> 0) then
    begin
      var Inputs := Integer(FBlockMap.DynamicMaddMask);
      var Original := J.NewLabel;
      var Done := J.NewLabel;
      J.Move(jw32, JT1, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).RangeValid))));
      J.Alu(jaAnd, jw32, JT1, JImm(Inputs));
      J.Branch(jcNe, jw32, JT1, JImm(Inputs), Original);
      J.VectorCall(RangeRoutine, PS2RegisterAccModel(False), Context);
      J.Jump(Done);
      J.Bind(Original);
      J.VectorCallAt(Routine, PS2RegisterAccModel(Subtract), Context);
      J.Bind(Done);
    end
    else
      J.VectorCallAt(Routine, PS2RegisterAccModel(Subtract), Context);
  end
  else
  begin
    var Math := vrmAdd;
    if Kind in [rkMul, rkMadd, rkMsub, rkOpMula, rkOpMsub] then
      Math := vrmMul;
    if FEmitRZ then
      J.VectorCall(PS2RegisterMathNativeFor(Math, rmTruncate), PS2RegisterMathModel(Math), JImm(0))
    else
      J.VectorCallAt(
        JMem(jrSelf, Integer(NativeInt(@FMath[Math]) - NativeInt(Self))),
        PS2RegisterMathModel(Math),
        JImm(0)
      );
    if Kind in [rkMadd, rkMsub, rkOpMsub] then
    begin
      J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FJitProductFlags) - NativeInt(Self))), JT0);
      if Kind in [rkMsub, rkOpMsub] then
      begin
        J.Move(jw32, JT1, JImm($80000000));
        J.VectorBroadcast(jv2, JT1);
        J.VectorAlu(jvaXor, jv0, jv2);
      end;
      J.VectorShuffle(jv1, jv0, $E4); // retain the rounded product, never FMA
      EmitLoadVF(jv0, 32);
      J.VectorCallAt(
        JMem(jrSelf, Integer(NativeInt(@FMath[vrmAdd]) - NativeInt(Self))),
        PS2RegisterMathModel(vrmAdd),
        JImm(0)
      );
      J.Alu(jaOr, jw32, JT0, JMem(jrSelf, Integer(NativeInt(@FJitProductFlags) - NativeInt(Self))));
    end;
  end;
  if StagedFlags then
    J.Bind(StagedDone);
  if VertexFlags then
    EmitRegisterFlags(Mask, StagedDone)
  else
    EmitRegisterFlags(Mask, -1);
  if (FEmitStageKind <> smNone) and not StagedFlags and not VertexFlags then
    J.Bind(StagedDone);
  Inc(FJitVectorOps);
  Result := True;
end;

procedure TPS2VUCore.EmitRegisterFlags(Mask: Cardinal; Prepared: TJitLabel);
begin
  var J := FJit;
  ProfileMark('register-mac-status');
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if FEmitMacroPrefix then
  begin
    // Arithmetic cannot clear the incoming sticky Z/S bits. Keep the
    // intermediate O/U contribution and retain this MAC for a stop.
    J.Move(jw32, JS2, JT0);
    if Mask <> 0 then
    begin
      if Mask <> 15 then
        J.Alu(jaAnd, jw32, JT0, JImm((Mask shl 8) or (Mask shl 12)));
      J.Alu(jaOr, jw32, JS1, JT0);
    end;
    Exit;
  end;
{$ENDIF}
  if FEmitStickyPoll then
  begin
    if FBlockMap.PollMadd and FLazyPending then
    begin
      // Sign and zero are already sticky. A zero overflow/underflow
      // mask leaves the pending group unchanged.
      var Same := J.NewLabel;
      J.BranchTest(jcEq, jw32, JT0, JT0, Same);
      if Mask <> 15 then
        J.Alu(jaAnd, jw32, JT0, JImm((Mask shl 8) or (Mask shl 12)));
      J.Alu(jaOr, jw32, JMem(jrSelf, Integer(NativeInt(@FJitLazyMAC) - NativeInt(Self))), JT0);
      J.Bind(Same);
      Exit;
    end;
    J.Move(jw32, JT3, JT0);
    if Mask <> 15 then
      J.Alu(jaAnd, jw32, JT3, JImm((Mask shl 8) or (Mask shl 12)));
    EmitLazyMAC;
    Exit;
  end;
  var Unchanged: TJitLabel := -1;
  if Mask = 0 then
    J.Move(jw32, JT3, JImm(0))
  else
  begin
    var Lanes := Mask;
    var Value := jv0;
    var Known: TJitLabel := -1;
    if FEmitLazyFlags then
    begin
      // Only sticky bits survive these deferred events. Once ZS and SS
      // are set, this result can only contribute underflow/overflow.
      Known := J.NewLabel;
      J.Move(jw32, JT1, JMem(jrSelf, Integer(NativeInt(@S.Status) - NativeInt(Self))));
      J.Alu(jaAnd, jw32, JT1, JImm($C0));
      if PS2VectorAVX512 and ((FIndex = 1) or FLazyPending) then
      begin
        // VU1 clears the accumulator on entry. VU0 must store its first
        // deferred event even if there is nothing new to OR into it.
        Unchanged := J.NewLabel;
        J.Alu(jaOr, jw32, JT1, JT0);
        J.Branch(jcEq, jw32, JT1, JImm($C0), Unchanged);
        J.Alu(jaAnd, jw32, JT1, JImm($C0));
      end;
      J.Move(jw32, JT3, JImm(0));
      J.Branch(jcEq, jw32, JT1, JImm($C0), Known);
    end;
    if FEmitLazyFlags then
    begin
      // Only sticky groups survive this event: lane order within them does
      // not matter, so keep x in the lowest bit (EmitLazyFlush).
      Lanes := VectorLaneMask(Mask);
    end
    else
    begin
      Value := jv2;
      J.VectorShuffle(Value, jv0, $1B); // MAC field order: w,z,y,x
    end;
    if ((FIndex = 0) or (FEmitPC >= 0)) and PS2VectorAVX512 then
      J.VectorMask(jvmSignZero, jrT3, Value)
    else
    begin
      J.VectorMask(jvmSign, jrT1, Value);
      J.VectorMask(jvmZero, jrT3, Value);
      J.Shift(jsShl, jw32, jrT1, 4);
      J.Alu(jaOr, jw32, JT3, JT1);
    end;
    if FEmitLazyFlags then
      J.Bind(Known);
    J.Alu(jaOr, jw32, JT3, JT0);
    // Sign/zero masks have only four bits; the math routine returns only
    // underflow/overflow groups. One mask covers all groups, none for xyzw.
    if Mask <> 15 then
      J.Alu(jaAnd, jw32, JT3, JImm(Lanes or (Lanes shl 4) or (Mask shl 8) or (Mask shl 12)));
  end;
  if Prepared >= 0 then
    J.Bind(Prepared);
  EmitRegisterMAC;
  if Unchanged >= 0 then
    J.Bind(Unchanged);
end;

procedure TPS2VUCore.EmitRegisterMAC;
begin
  var J := FJit;
  if FEmitLazyFlags then
  begin
    EmitLazyMAC;
    Exit;
  end;
  if FEmitMacroFlags then
  begin
    J.Move(jw32, JS2, JT3);
    J.Alu(jaOr, jw32, JS1, JT3);
  end
  else
  begin
    J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@S.MAC) - NativeInt(Self))), JT3);
    EmitStatus;
  end;
end;

function TPS2VUCore.EmitScalarUpper(Op: Cardinal): Boolean;
type
  TArithmetic = (akAdd, akSub, akMul, akMadd, akMsub, akOpMula, akOpMsub);
var
  Kind: TArithmetic;
begin
  Result := False;
  var F := Op and $3F;
  var Target := Integer((Op shr 6) and 31);
  var Acc := F >= $3C;
  if Acc then
  begin
    F := ((Op shr 4) and $7C) or (Op and 3);
    Target := 32;
    if F = $2F then
      Exit(True); // NOP
  end;
  case F of
    $00..$03, $20, $22, $28:
      Kind := akAdd;
    $04..$07, $24, $26, $2C:
      Kind := akSub;
    $08..$0B, $21, $23, $29:
      Kind := akMadd;
    $0C..$0F, $25, $27, $2D:
      Kind := akMsub;
    $18..$1C, $1E, $2A:
      Kind := akMul;
    $2E:
      if Acc then
        Kind := akOpMula
      else
        Kind := akOpMsub;
  else
    Exit;
  end;
  var J := FJit;
  var Fs := Integer((Op shr 11) and 31);
  var Ft := Integer((Op shr 16) and 31);
  var Mask := (Op shr 21) and 15;
  var Operand := JAddr(jrSelf, Integer(NativeInt(@FJitOperand) - NativeInt(Self)));
  var Product := JAddr(jrSelf, Integer(NativeInt(@FJitProduct) - NativeInt(Self)));
  var Value := JAddr(jrSelf, Integer(NativeInt(@FUpperValue) - NativeInt(Self)));
  var Flags := JAddr(jrSelf, Integer(NativeInt(@FJitFlags) - NativeInt(Self)));
  var ProductFlags := JAddr(jrSelf, Integer(NativeInt(@FJitProductFlags) - NativeInt(Self)));
  var A := JAddr(jrS0, Fs * 16);
  var B := JAddr(jrS0, Ft * 16);
  if Kind in [akOpMula, akOpMsub] then
  begin
    Mask := Mask and $E;
    for var K := 0 to 3 do
    begin
      if K = 3 then
        J.Move(jw32, JT0, JImm(0))
      else
        J.Move(jw32, JT0, JMem(jrS0, Fs * 16 + ((K + 1) mod 3) * 4));
      J.Move(jw32, JMem(jrSelf, Operand.Disp + K * 4), JT0);
      if K < 3 then
        J.Move(jw32, JT0, JMem(jrS0, Ft * 16 + ((K + 2) mod 3) * 4));
      J.Move(jw32, JMem(jrSelf, Value.Disp + K * 4), JT0);
    end;
    A := Operand;
    B := Value;
  end
  else if (F <= $1B) or (F = $1C) or (F = $1E) or (F in [$20..$27]) then
  begin
    if (F = $1C) or (F in [$20, $21, $24, $25]) then
      J.Move(jw32, JT0, JMem(jrSelf, Integer(NativeInt(@S.Q) - NativeInt(Self))))
    else if (F = $1E) or (F in [$22, $23, $26, $27]) then
      J.Move(jw32, JT0, JMem(jrSelf, Integer(NativeInt(@S.I) - NativeInt(Self))))
    else
      J.Move(jw32, JT0, JMem(jrS0, Ft * 16 + Integer(Op and 3) * 4));
    J.Move(jw64, JT1, JT0);
    J.Shift(jsShl, jw64, jrT1, 32);
    J.Alu(jaOr, jw64, JT0, JT1);
    J.Move(jw64, JMem(jrSelf, Operand.Disp), JT0);
    J.Move(jw64, JMem(jrSelf, Operand.Disp + 8), JT0);
    B := Operand;
  end;
  case Kind of
    akAdd:
      J.Call(@PS2Add4, [A, B, Value, Flags]);
    akSub:
      begin
        for var K := 0 to 1 do
        begin
          J.Move(jw64, JT0, JMem(B.Reg, B.Disp + K * 8));
          J.Move(jw64, JT1, JImm(Int64($8000000080000000)));
          J.Alu(jaXor, jw64, JT0, JT1);
          J.Move(jw64, JMem(jrSelf, Operand.Disp + K * 8), JT0);
        end;
        J.Call(@PS2Add4, [A, Operand, Value, Flags]);
      end;
    akMul:
      J.Call(@PS2Mul4, [A, B, Value, Flags]);
    akMadd, akMsub, akOpMula, akOpMsub:
      begin
        J.Call(@PS2Mul4, [A, B, Product, ProductFlags]);
        if Kind = akOpMula then
        begin
          for var K := 0 to 1 do
          begin
            J.Move(jw64, JT0, JMem(jrSelf, Product.Disp + K * 8));
            J.Move(jw64, JMem(jrSelf, Value.Disp + K * 8), JT0);
          end;
          J.Move(jw32, JT0, JMem(jrSelf, ProductFlags.Disp));
          J.Move(jw32, JMem(jrSelf, Flags.Disp), JT0);
        end
        else
        begin
          if Kind <> akMadd then
            for var K := 0 to 1 do
            begin
              J.Move(jw64, JT0, JMem(jrSelf, Product.Disp + K * 8));
              J.Move(jw64, JT1, JImm(Int64($8000000080000000)));
              J.Alu(jaXor, jw64, JT0, JT1);
              J.Move(jw64, JMem(jrSelf, Product.Disp + K * 8), JT0);
            end;
          J.Call(@PS2Add4, [JAddr(jrSelf, Integer(NativeInt(@S.ACC) - NativeInt(Self))), Product, Value, Flags]);
          J.Move(jw32, JT0, JMem(jrSelf, ProductFlags.Disp));
          J.Alu(jaOr, jw32, JMem(jrSelf, Flags.Disp), JT0);
        end;
      end;
  end;
  ProfileMark('mac-status');
  EmitFlags(Mask);
  J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FUpperReg) - NativeInt(Self))), JImm(Target));
  J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FUpperMask) - NativeInt(Self))), JImm(Mask));
  Result := True;
end;

// MAC/status updates with a compile-time field mask. No work or flags from
// an unwritten field may leak into them.
procedure TPS2VUCore.EmitFlags(Mask: Cardinal);
begin
  var J := FJit;
  J.Move(jw32, JT3, JImm(0));
  for var K := 0 to 3 do
    if (Mask and FieldBit(K)) <> 0 then
    begin
      var NonZero := J.NewLabel;
      J.Move(jw32, JT0, JMem(jrSelf, Integer(NativeInt(@FUpperValue) - NativeInt(Self)) + K * 4));
      J.Move(jw32, JT1, JT0);
      J.Shift(jsShr, jw32, jrT1, 31);
      J.Shift(jsShl, jw32, jrT1, 7 - K);
      J.Alu(jaOr, jw32, JT3, JT1);
      J.Alu(jaAnd, jw32, JT0, JImm($7FFFFFFF));
      J.Branch(jcNe, jw32, JT0, JImm(0), NonZero);
      J.Alu(jaOr, jw32, JT3, JImm(FieldBit(K)));
      J.Bind(NonZero);
      J.Move(jw32, JT0, JMem(jrSelf, Integer(NativeInt(@FJitFlags) - NativeInt(Self))));
      J.Move(jw32, JT1, JT0);
      J.Alu(jaAnd, jw32, JT0, JImm(1 shl K));
      J.Shift(jsShl, jw32, jrT0, 15 - 2 * K);
      J.Alu(jaOr, jw32, JT3, JT0);
      J.Alu(jaAnd, jw32, JT1, JImm(16 shl K));
      J.Shift(jsShl, jw32, jrT1, 7 - 2 * K);
      J.Alu(jaOr, jw32, JT3, JT1);
    end;
  if FEmitLazyFlags then
  begin
    EmitLazyMAC;
    Exit;
  end;
  J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@S.MAC) - NativeInt(Self))), JT3);
  EmitStatus;
end;


// S.Status from the MAC flag in T3 (EmitFlags's, EmitRegisterFlags's): each
// group (Z, S, U, O) with a field set sets its bit and its sticky bit, six
// above; I, D and the sticky bits stay. Without branches (results' signs and
// zeros change from one vertex to the next): the exact MAC lookup gives
// each group's nonzero bit in bits 0..3 of T1.
procedure TPS2VUCore.EmitStatus;
begin
  var J := FJit;
  // Fold deferred flags and this event into one status update. Only
  // the latter contributes to the non-sticky bits. Neither lookup
  // depends on the previous status register's store.
  if FLazyPending then
  begin
    var Lazy := JMem(jrSelf, Integer(NativeInt(@FJitLazyMAC) - NativeInt(Self)));
    J.Move(jw32, JT1, Lazy);
    EmitMACGroups;
    J.Move(jw32, JT4, JT1);
    J.Move(jw32, Lazy, JImm(0));
  end;
  J.Move(jw32, JT1, JT3);
  EmitMACGroups;
  if FLazyPending then
  begin
    J.Alu(jaOr, jw32, JT4, JT1);
    J.Shift(jsShl, jw32, jrT4, 6);
    J.Alu(jaOr, jw32, JT1, JT4);
    FLazyPending := False;
  end
  else
  begin
    J.Move(jw32, JT0, JT1);
    J.Shift(jsShl, jw32, jrT0, 6);
    J.Alu(jaOr, jw32, JT1, JT0);
  end;
  J.Move(jw32, JT0, JMem(jrSelf, Integer(NativeInt(@S.Status) - NativeInt(Self))));
  J.Alu(jaAnd, jw32, JT0, JImm($FF0));
  J.Alu(jaOr, jw32, JT0, JT1);
  J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@S.Status) - NativeInt(Self))), JT0);
end;

// JT1's four MAC groups to status bits 0..3. Only JT0 is clobbered; mask the
// index as the old reduction did, including synthetic aliased callers.
procedure TPS2VUCore.EmitMACGroups;
begin
  var J := FJit;
  J.Alu(jaAnd, jw32, JT1, JImm($FFFF));
  J.Move(jw64, JT0, JImm(NativeInt(@MACGroups[0])));
  J.LoadIndexed(jw8, jrT1, jrT0, jrT1, False);
end;

// The first deferred result starts a new group. A plain store avoids both
// clearing the accumulator on entry and reading back that zero to OR it.
procedure TPS2VUCore.EmitLazyMAC;
begin
  var Lazy := JMem(jrSelf, Integer(NativeInt(@FJitLazyMAC) - NativeInt(Self)));
  if FLazyPending or ((FIndex = 1) and PS2VectorAVX512) then
    FJit.Alu(jaOr, jw32, Lazy, JT3)
  else
    FJit.Move(jw32, Lazy, JT3);
  FLazyPending := True;
end;

// The sticky bits of the events since the last worked-out status whose own
// status nothing reads (FJitLazyMAC, see EmitBody) into S.Status: before the
// next status is worked out or a helper may look at it. Their Z, S, U and O
// bits are only seen replaced by a later event's, and I and D are DIV's, as
// those sticky bits are. (T3 and T2 kept.)

procedure TPS2VUCore.EmitLazyFlush;
begin
  if not FLazyPending then
    Exit;
  FLazyPending := False;
  var J := FJit;
  var Lazy := JMem(jrSelf, Integer(NativeInt(@FJitLazyMAC) - NativeInt(Self)));
  J.Move(jw32, JT1, Lazy);
  EmitMACGroups;
  J.Shift(jsShl, jw32, jrT1, 6);
  J.Alu(jaOr, jw32, JMem(jrSelf, Integer(NativeInt(@S.Status) - NativeInt(Self))), JT1);
  J.Move(jw32, Lazy, JImm(0));
end;

// Pipeline bookkeeping with the pair's operands already known. Calls only
// on stalls, an in-flight XGKICK or the diagnostic trace path.
procedure TPS2VUCore.EmitPrepare(const P: TPS2VUPair);
var
  J: TJitAsm;

  function M(Address: Pointer): TJitOp;
  begin
    Result := JMem(jrSelf, Integer(NativeInt(Address) - NativeInt(Self)));
  end;

  procedure Source(Reg: Integer; Mask: Cardinal);
  begin
    if (Reg <= 0) or (Mask = 0) then
      Exit;
    if Mask = $F then
    begin
      var Ready := J.NewLabel;
      J.Move(jw64, JT1, M(@FReadyAny[Reg]));
      J.Branch(jcLe, jw64, JT1, JT0, Ready);
      J.Move(jw64, JT0, JT1);
      J.Bind(Ready);
      Exit;
    end;
    for var K := 0 to 3 do
      if (Mask and FieldBit(K)) <> 0 then
      begin
        var Ready := J.NewLabel;
        J.Move(jw64, JT1, M(@FReady[Reg, K]));
        J.Branch(jcLe, jw64, JT1, JT0, Ready);
        J.Move(jw64, JT0, JT1);
        J.Bind(Ready);
      end;
  end;

  procedure Drain(Clip: Boolean);
  var
    Count, Ready, Base, Values, StatusValues, StatusBase: TJitOp;
  begin
    if Clip then
    begin
      Count := M(@S.ClipQCount);
      Ready := M(@S.ClipQReady[0]);
      Base := M(@S.ClipBase);
      Values := M(@S.ClipQValue[0]);
    end
    else
    begin
      Count := M(@S.FlagQCount);
      Ready := M(@S.FlagQReady[0]);
      Base := M(@S.MACBase);
      Values := M(@S.FlagQMAC[0]);
      StatusValues := M(@S.FlagQStatus[0]);
      StatusBase := M(@S.StatusBase);
    end;
    var Again := J.NewLabel;
    var Done := J.NewLabel;
    J.Bind(Again);
    J.Move(jw32, JT0, Count);
    J.Branch(jcLe, jw32, JT0, JImm(0), Done);
    J.Move(jw64, JT1, Ready);
    J.Branch(jcGt, jw64, JT1, M(@S.Cycles), Done);
    J.Move(jw32, JT1, Values);
    J.Move(jw32, Base, JT1);
    if not Clip then
    begin
      J.Move(jw32, JT1, StatusValues);
      J.Move(jw32, StatusBase, JT1);
    end;
    for var K := 1 to 3 do
    begin
      var Keep := J.NewLabel;
      J.Branch(jcLe, jw32, JT0, JImm(K), Keep);
      J.Move(jw32, JT1, JMem(jrSelf, Values.Disp + K * 4));
      J.Move(jw32, JMem(jrSelf, Values.Disp + (K - 1) * 4), JT1);
      J.Move(jw64, JT1, JMem(jrSelf, Ready.Disp + K * 8));
      J.Move(jw64, JMem(jrSelf, Ready.Disp + (K - 1) * 8), JT1);
      if not Clip then
      begin
        J.Move(jw32, JT1, JMem(jrSelf, StatusValues.Disp + K * 4));
        J.Move(jw32, JMem(jrSelf, StatusValues.Disp + (K - 1) * 4), JT1);
      end;
      J.Bind(Keep);
    end;
    J.Alu(jaSub, jw32, Count, JImm(1));
    J.Jump(Again);
    J.Bind(Done);
  end;

  procedure Delay(DelayAddress, PendingAddress, ValueAddress: Pointer; Wait: Boolean);
  begin
    var Done := J.NewLabel;
    J.Move(jw32, JT0, M(DelayAddress));
    J.Branch(jcLe, jw32, JT0, JImm(0), Done);
    J.Alu(jaSub, jw32, JT0, JImm(1));
    J.Move(jw32, M(DelayAddress), JT0);
    if not Wait then
      J.Branch(jcNe, jw32, JT0, JImm(0), Done);
    if Wait then
      J.Move(jw32, M(DelayAddress), JImm(0));
    J.Move(jw32, JT1, M(PendingAddress));
    J.Move(jw32, M(ValueAddress), JT1);
    J.Bind(Done);
  end;

begin
  J := FJit;
  if DividerLatency(P.Lower, P.Upper) <> 0 then
  begin
    J.Call(@TPS2VUCore.PreparePair, [JSelf, JCtx]);
    Exit;
  end;
  var Done := J.NewLabel;
  var Normal := J.NewLabel;
  J.Branch(jcEq, jw64, M(@RunTrace), JImm(0), Normal);
  J.Call(@TPS2VUCore.PreparePair, [JSelf, JCtx]);
  J.Jump(Done);
  J.Bind(Normal);
  ProfileMark('hazards');
  J.Move(jw64, JT0, M(@S.Cycles));
  Source(P.U.S1, P.U.M1);
  Source(P.U.S2, P.U.M2);
  Source(P.L.S1, P.L.M1);
  Source(P.L.S2, P.L.M2);
  var NoStall := J.NewLabel;
  J.Branch(jcLe, jw64, JT0, M(@S.Cycles), NoStall);
  J.Alu(jaSub, jw64, JT0, M(@S.Cycles));
  J.Call(@TPS2VUCore.AdvanceCycles, [JSelf, JT0]);
  J.Bind(NoStall);
  var NoKick := J.NewLabel;
  J.Move(jw8, JT0, M(@FKickPending));
  J.Branch(jcEq, jw32, JT0, JImm(0), NoKick);
  J.Move(jw64, JT0, M(@S.Cycles));
  J.Branch(jcLt, jw64, JT0, M(@FKickDue), NoKick);
  J.Call(@TPS2VUCore.TakeKick, [JSelf, JImm(0)]);
  J.Bind(NoKick);
  ProfileMark('clip-queue');
  Drain(True);
  J.Move(jw32, JT0, M(@S.ClipBase));
  J.Move(jw32, M(@FClipVisible), JT0);
  ProfileMark('flag-queue');
  Drain(False);
  ProfileMark('prepare-control');
  J.Move(jw8, JT0, M(@S.BranchPending));
  J.Move(jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Branching))), JT0);
  J.Move(jw32, JT0, M(@S.BranchTarget));
  J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Target))), JT0);
  J.Move(jw8, JT0, M(@S.EndPending));
  J.Move(jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Ending))), JT0);
  J.Move(jw8, M(@S.BranchPending), JImm(0));
  var Immediate := (P.Upper and $80000000) <> 0;
  Delay(@S.QDelay, @S.PendingQ, @S.Q, not Immediate and ((P.Lower and $FE0007FF) = $800003BF));
  Delay(@S.PDelay, @S.PendingP, @S.P, not Immediate and ((P.Lower and $FE0007FF) = $800007BF));
  EmitVIHistory(P);
  J.Move(jw32, M(@FUpperReg), JImm(-1));
  J.Move(jw32, M(@FLowerReg), JImm(-1));
  J.Bind(Done);
end;

procedure TPS2VUCore.EmitVIHistory(const P: TPS2VUPair);
var
  J: TJitAsm;

  function M(Address: Pointer): TJitOp;
  begin
    Result := JMem(jrSelf, Integer(NativeInt(Address) - NativeInt(Self)));
  end;

begin
  J := FJit;
  J.Move(jw32, JT0, M(@FLoadReg));
  J.Move(jw32, M(@FBranchReg), JT0);
  J.Move(jw32, JT0, M(@FLoadOld));
  J.Move(jw32, M(@FBranchOld), JT0);
  var Reg := P.VIWrite;
  J.Move(jw32, M(@FLoadReg), JImm(Reg));
  if Reg >= 0 then
  begin
    J.Move(jw32, JT0, JMem(jrS3, Reg * 4));
    J.Move(jw32, M(@FLoadOld), JT0);
  end;
end;

procedure TPS2VUCore.EmitCommit(const P: TPS2VUPair);
var
  J: TJitAsm;

  function M(Address: Pointer): TJitOp;
  begin
    Result := JMem(jrSelf, Integer(NativeInt(Address) - NativeInt(Self)));
  end;

  // Destination and mask are constants, including helper-backed operations.
  // Commit lower first: the upper half wins overlapping fields.
  procedure Commit(Upper: Boolean);
  var
    Reg: Integer;
    Mask: Cardinal;
    Value: TJitOp;
  begin
    if not Upper and FLowerDirect then
      Exit;
    if Upper then
    begin
      Value := M(@FUpperValue);
      Mask := (P.Upper shr 21) and 15;
      Reg := Integer((P.Upper shr 6) and 31);
      var F := P.Upper and $3F;
      if F >= $3C then
      begin
        F := ((P.Upper shr 4) and $7C) or (P.Upper and 3);
        case F of
          $00..$0F, $18..$1C, $1E, $20..$2A, $2C..$2E:
            Reg := 32;
          $10..$17, $1D:
            Reg := Integer((P.Upper shr 16) and 31);
        else
          Reg := -1;
        end;
        if F = $2E then
          Mask := Mask and $E;
      end
      else
      begin
        if F > $2F then
          Reg := -1;
        if F = $2E then
          Mask := Mask and $E;
      end;
    end
    else
    begin
      Value := M(@FLowerValue);
      Mask := (P.Lower shr 21) and 15;
      Reg := -1;
      if (P.Upper and $80000000) = 0 then
      begin
        if (P.Lower shr 25) = 0 then
          Reg := Integer((P.Lower shr 16) and 31)
        else if (P.Lower and $8000003C) = $8000003C then
          if (((P.Lower shr 4) and $7C) or (P.Lower and 3)) in [$30, $31, $34, $36, $3D, $40, $41, $64] then
            Reg := Integer((P.Lower shr 16) and 31);
      end;
    end;
    if (Reg <= 0) or (Mask = 0) then
      Exit;
    var Target := VFOperand(Reg);
    if Upper and FEmitVectorResult then
    begin
      var Lanes: Byte := 0;
      for var K := 0 to 3 do
        if Mask and FieldBit(K) <> 0 then
          Lanes := Lanes or (Byte(1) shl K);
      EmitStoreVF(Reg, jv0, Lanes);
      Exit;
    end;
    KeepForget(Reg);
    // (Field by field: the staged value was often just written a field at a
    // time, and a wider load of it would wait for those stores.)
    for var K := 0 to 3 do
    begin
      if (Mask and FieldBit(K)) = 0 then
        Continue;
      J.Move(jw32, JT0, JMem(jrSelf, Value.Disp + K * 4));
      J.Move(jw32, JMem(Target.Reg, Target.Disp + K * 4), JT0);
    end;
  end;

begin
  J := FJit;
  ProfileMark('commit');
  Commit(False);
  if FEmitStageKind = smFlagsOnly then
    Exit;
  if FEmitStageKind = smIntermediate then
  begin
    if FEmitPrepared then
      Exit;
    var Staged := J.NewLabel;
    J.Branch(jcNe, jw8, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).StagedMaddValid))), JImm(0), Staged);
    Commit(True);
    J.Bind(Staged);
  end
  else
    Commit(True);
end;

procedure TPS2VUCore.EmitFinish(const P: TPS2VUPair);
var
  J: TJitAsm;

  function M(Address: Pointer): TJitOp;
  begin
    Result := JMem(jrSelf, Integer(NativeInt(Address) - NativeInt(Self)));
  end;

  procedure Note(const R: TPS2VURegUse);
  begin
    if (R.Dest <= 0) or (R.DestMask = 0) then
      Exit;
    for var K := 0 to 3 do
      if (R.DestMask and FieldBit(K)) <> 0 then
        J.Move(jw64, M(@FReady[R.Dest, K]), JT4);
    J.Move(jw64, M(@FReadyAny[R.Dest]), JT4);
  end;

begin
  J := FJit;
  EmitCommit(P);
  ProfileMark('ready-writes');
  J.Move(jw64, JT4, M(@S.Cycles));
  J.Alu(jaAdd, jw64, JT4, JImm(4));
  Note(P.U);
  Note(P.L);
  ProfileMark('flag-enqueue');
  if P.SetsFlags then
  begin
    var Full := J.NewLabel;
    J.Move(jw32, JT0, M(@S.FlagQCount));
    J.Branch(jcGe, jw32, JT0, JImm(4), Full);
    J.Move(jw64, JT2, JT0);
    J.Shift(jsShl, jw64, jrT2, 2);
    J.Alu(jaAdd, jw64, JT2, JSelf);
    J.Move(jw32, JT1, M(@S.MAC));
    J.Move(jw32, JMem(jrT2, M(@S.FlagQMAC[0]).Disp), JT1);
    J.Move(jw32, JT1, M(@S.Status));
    J.Move(jw32, JMem(jrT2, M(@S.FlagQStatus[0]).Disp), JT1);
    J.Shift(jsShl, jw32, jrT0, 3);
    J.Move(jw64, JT2, JSelf);
    J.Alu(jaAdd, jw64, JT2, JT0);
    J.Move(jw64, JMem(jrT2, M(@S.FlagQReady[0]).Disp), JT4);
    J.Alu(jaAdd, jw32, M(@S.FlagQCount), JImm(1));
    J.Bind(Full);
  end;
  ProfileMark('finish-control');
  J.Alu(jaAdd, jw64, M(@Executed), JImm(1));
  J.Alu(jaAdd, jw64, M(@S.Cycles), JImm(1));
  var Count := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Count)));
  var Limit := JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Limit)));
  J.Alu(jaAdd, jw32, Count, JImm(1));
  var NoTrace := J.NewLabel;
  J.Move(jw32, JT0, Count);
  J.Alu(jaSub, jw32, JT0, Limit);
  J.Alu(jaAdd, jw32, JT0, JImm(63));
  J.Branch(jcLt, jw32, JT0, JImm(0), NoTrace);
  J.Shift(jsShl, jw32, jrT0, 2);
  J.Move(jw64, JT2, JSelf);
  J.Alu(jaAdd, jw64, JT2, JT0);
  J.Move(jw32, JT1, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).PC))));
  J.Move(jw32, JMem(jrT2, M(@LoopTrace[0]).Disp), JT1);
  J.Bind(NoTrace);
  J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).PC))));
  J.Alu(jaAdd, jw32, JT0, JImm(8));
  J.Alu(jaAnd, jw32, JT0, JImm(FCodeMask));
  var Sequential := J.NewLabel;
  J.Move(jw8, JT1, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Branching))));
  J.Branch(jcEq, jw32, JT1, JImm(0), Sequential);
  J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Target))));
  J.Bind(Sequential);
  J.Move(jw32, M(@S.TPC), JT0);
  var NotEnding := J.NewLabel;
  var Done := J.NewLabel;
  J.Move(jw8, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Ending))));
  J.Branch(jcEq, jw32, JT0, JImm(0), NotEnding);
  J.Move(jw8, M(@S.Running), JImm(0));
  J.Move(jw8, M(@S.EndPending), JImm(0));
  J.Jump(Done);
  J.Bind(NotEnding);
  if (P.Upper and $40000000) <> 0 then
    J.Move(jw8, M(@S.EndPending), JImm(1));
  J.Bind(Done);
end;

function EFULength(V: PPS2Reg128): Cardinal; forward;

function EFUInverseLength(V: PPS2Reg128): Cardinal; forward;

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
// RSQRT keeps its Double root through the division. Even a zero
// numerator must evaluate the root before returning the requested sign.
function VUScalarRootQuotient(A, B, Status: PCardinal): Cardinal;
asm
        .       NOFRAME
        mov     eax, [rdx]
        mov     r11d, [rcx]
        test    eax, $7F800000
        jz      @@ZeroDenom
        test    eax, eax
        js      @@Negative

@@Positive:
  // Lift the nonzero magnitude, including exponent 255, to Double.
  // The exponent bias increases by 896 and the fraction gains 29 bits.
        mov     r9, $3800000000000000
        SHL     rax, 29
        add     rax, r9
        movq    xmm5, rax
        sqrtsd  xmm5, xmm5
        mov     eax, r11d
        mov     r10d, eax
        AND     eax, $7FFFFFFF
        AND     r10d, $80000000
        SHL     r10, 32
        test    eax, $7F800000
        jz      @@Zero
        SHL     rax, 29
        add     rax, r9
        OR      rax, r10
        movq    xmm4, rax
        divsd   xmm4, xmm5
        cvtsd2ss xmm4, xmm4
        movd    eax, xmm4
        ret

@@Zero:
        mov     eax, r11d
        AND     eax, $80000000
        ret

@@ZeroDenom:
        OR      dword ptr[r8], $820
        mov     eax, r11d
        OR      eax, $7FFFFFFF
        ret

@@Negative:
        OR      dword ptr[r8], $410
        AND     eax, $7FFFFFFF
        jmp     @@Positive
end;

// The DIV datapath. Unlike host Singles the VU uses exponent 255 for
// finite values and treats exponent 0 as signed zero. The ordinary inputs
// convert exactly to Double. Keep both original host rounding operations.
function VUScalarQuotient(A, B, Status: PCardinal): Cardinal;
asm
        .       NOFRAME
        mov     eax, [rcx]
        mov     r9d, [rdx]
        mov     ecx, eax
        mov     edx, r9d
        AND     ecx, $7F800000
        AND     edx, $7F800000
        jz      @@ZeroDenom
        test    ecx, ecx
        jz      @@ZeroNumer
        cmp     ecx, $7F800000
        je      @@Wide
        cmp     edx, $7F800000
        je      @@Wide
        movd    xmm4, eax
        movd    xmm5, r9d
        cvtss2sd xmm4, xmm4
        cvtss2sd xmm5, xmm5

@@Divide:
        divsd   xmm4, xmm5
        cvtsd2ss xmm4, xmm4
        movd    eax, xmm4
        ret

@@ZeroDenom:
        test    ecx, ecx
        jnz     @@NonzeroNumer
        OR      dword ptr[r8], $410
        jmp     @@Saturate

@@NonzeroNumer:
        OR      dword ptr[r8], $820

@@Saturate:
        XOR     eax, r9d
        OR      eax, $7FFFFFFF
        ret

@@ZeroNumer:
        XOR     eax, r9d
        AND     eax, $80000000
        ret

@@Wide:
  // Both exponents are nonzero. Expand the magnitude and add the
  // difference between exponent biases, then supply the original sign.
        mov     r11, $3800000000000000
        mov     ecx, eax
        AND     ecx, $7FFFFFFF
        SHL     rcx, 29
        add     rcx, r11
        AND     eax, $80000000
        SHL     rax, 32
        OR      rcx, rax
        movq    xmm4, rcx
        mov     edx, r9d
        AND     edx, $7FFFFFFF
        SHL     rdx, 29
        add     rdx, r11
        AND     r9d, $80000000
        SHL     r9, 32
        OR      rdx, r9
        movq    xmm5, rdx
        jmp     @@Divide
end;
{$ENDIF}

// Mask in quadwords before converting to bytes. The reuse marker and
// the transfer then use exactly the same wrapped index.
procedure TPS2VUCore.EmitDataAddress(Target: TJitReg; const Data: TJitOp);
begin
  FJit.Alu(jaAnd, jw32, JReg(Target), JImm(FDataMask shr 4));
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  if (FIndex = 1) and (FDataMask = $3FFF) and PS2VectorAVX2 then
    FJit.StoreIndexedByte(jrSelf, Target, Integer(NativeInt(@FTouched) - NativeInt(Self)), 1);
{$ENDIF}
  FJit.Shift(jsShl, jw32, Target, 4);
  FJit.Alu(jaAdd, jw64, JReg(Target), Data);
end;

function TPS2VUCore.EmitLower(Op: Cardinal): Boolean;
var
  J: TJitAsm;

  function M(Address: Pointer): TJitOp;
  begin
    Result := JMem(jrSelf, Integer(NativeInt(Address) - NativeInt(Self)));
  end;

  procedure BranchOperand(Reg: Integer; Dst: TJitReg);
  begin
    // VI00 never has a delayed write. Zero denotes a dynamic history.
    if (FEmitBranchVI = 0) or (FEmitBranchVI = IncomingVIHistory) then
    begin
      var Delayed := M(@FBranchReg);
      var Value := M(@FBranchOld);
      if FEmitBranchVI = IncomingVIHistory then
      begin
        Delayed := M(@FLoadReg);
        Value := M(@FLoadOld);
      end;
      var Current := J.NewLabel;
      J.Move(jw32, JReg(Dst), JMem(jrS3, Reg * 4));
      J.Branch(jcNe, jw32, Delayed, JImm(Reg), Current);
      J.Move(jw32, JReg(Dst), Value);
      J.Bind(Current);
    end
    else if FEmitBranchVI = Reg then
      J.Move(jw32, JReg(Dst), M(@FLoadOld))
    else
      J.Move(jw32, JReg(Dst), JMem(jrS3, Reg * 4));
  end;

begin
  Result := True;
  J := FJit;
  var It := Integer((Op shr 16) and 15);
  var Is_ := Integer((Op shr 11) and 15);
  var Group := Op shr 25;
  if (Op and $80000000) = 0 then
  begin
    if Group in [$20, $21, $24, $25, $28, $29, $2C..$2F] then
    begin
      var Skip := J.NewLabel;
      if Group in [$28, $29, $2C..$2F] then
      begin
        if FEmitBranchTarget = vbtLocal then
          J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Target))), JImm((FEmitPC + 16) and Integer(FCodeMask)));
        BranchOperand(Is_, jrT0);
        // The high halves of both live and delayed VI values are ignored.
        // Moving bit 15 to the sign position also preserves the zero test.
        case Group of
          $28, $29:
            begin
              BranchOperand(It, jrT1);
              J.Alu(jaXor, jw32, JT0, JT1);
              if Group = $28 then
                J.BranchTest(jcNe, jw32, JT0, JImm($FFFF), Skip)
              else
                J.BranchTest(jcEq, jw32, JT0, JImm($FFFF), Skip);
            end;
          $2C:
            J.BranchTest(jcEq, jw32, JT0, JImm($8000), Skip);
          $2D, $2E:
            begin
              J.Shift(jsShl, jw32, jrT0, 16);
              if Group = $2D then
                J.Branch(jcLe, jw32, JT0, JImm(0), Skip)
              else
                J.Branch(jcGt, jw32, JT0, JImm(0), Skip);
            end;
          $2F:
            J.BranchTest(jcNe, jw32, JT0, JImm($8000), Skip);
        end;
      end;
      if Group in [$24, $25] then
      begin
        J.Move(jw32, JT2, JMem(jrS3, Is_ * 4));
        J.Shift(jsShl, jw32, jrT2, 3);
        J.Alu(jaAnd, jw32, JT2, JImm(FCodeMask));
      end
      else
      begin
        var Imm := SignExt11(Op);
        if FEmitPC >= 0 then
          J.Move(jw32, JT2, JImm((FEmitPC + 8 + Imm * 8) and Integer(FCodeMask)))
        else
        begin
          J.Move(jw32, JT2, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).PC))));
          J.Alu(jaAdd, jw32, JT2, JImm(8 + Imm * 8));
          J.Alu(jaAnd, jw32, JT2, JImm(FCodeMask));
        end;
      end;
      if (Group in [$21, $25]) and (It <> 0) then
      begin
        // A link is a 16-bit pair index, not a wrapped code address.
        if FEmitPC >= 0 then
          J.Move(jw32, JMem(jrS3, It * 4), JImm(((FEmitPC + 16) shr 3) and $FFFF))
        else
        begin
          J.Move(jw32, JT0, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).PC))));
          J.Alu(jaAdd, jw32, JT0, JImm(16));
          J.Shift(jsShr, jw32, jrT0, 3);
          J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
          J.Move(jw32, JMem(jrS3, It * 4), JT0);
        end;
      end;
      if FEmitBranchTarget = vbtLocal then
        J.Move(jw32, JMem(jrCtx, Integer(NativeUInt(@PPS2VURun(nil).Target))), JT2)
      else if FEmitBranchTarget = vbtPending then
        J.Move(jw8, M(@S.BranchPending), JImm(1));
      J.Move(jw32, M(@S.BranchTarget), JT2);
      J.Bind(Skip);
      Exit;
    end;
    // CLIP flag reads write VI1 (their opcode's apparent it field is part
    // of the immediate, not a register).
    if Group in [$10..$13, $1C] then
    begin
      if (Group = $11) and (FEmitClipSrc >= 0) then
      begin
        // (A scheduled run leaves the clip queue and its base as it worked
        // them out, see TPS2VUQueueSim.)
        J.Move(jw32, M(@S.Clip), JImm(Op and $FFFFFF));
        J.Move(jw32, M(@FJitClipSet), JImm(Op and $FFFFFF));
        Exit;
      end;
      if Group = $11 then
      begin
        J.Move(jw32, M(@S.Clip), JImm(Op and $FFFFFF));
        J.Move(jw32, M(@S.ClipBase), JImm(Op and $FFFFFF));
        J.Move(jw32, M(@S.ClipQCount), JImm(0));
        J.Move(jw32, M(@FClipVisible), JImm(Op and $FFFFFF));
        Exit;
      end;
      if (Group = $1C) and (It = 0) then
        Exit;
      if FEmitClipSrc >= 0 then
        J.Move(jw32, JT0, JMem(jrSelf, FEmitClipSrc))
      else
        J.Move(jw32, JT0, M(@FClipVisible));
      if Group = $1C then
      begin
        J.Alu(jaAnd, jw32, JT0, JImm($FFF));
        J.Move(jw32, JMem(jrS3, It * 4), JT0);
        Exit;
      end;
      var Zero := J.NewLabel;
      J.Move(jw32, JMem(jrS3, 4), JImm(0));
      case Group of
        $10:
          begin
            J.Alu(jaAnd, jw32, JT0, JImm($FFFFFF));
            J.Branch(jcNe, jw32, JT0, JImm(Op and $FFFFFF), Zero);
          end;
        $12:
          J.BranchTest(jcEq, jw32, JT0, JImm(Op and $FFFFFF), Zero);
        $13:
          begin
            J.Alu(jaOr, jw32, JT0, JImm(Op and $FFFFFF));
            J.Alu(jaAnd, jw32, JT0, JImm($FFFFFF));
            J.Branch(jcNe, jw32, JT0, JImm($FFFFFF), Zero);
          end;
      end;
      J.Move(jw32, JMem(jrS3, 4), JImm(1));
      J.Bind(Zero);
      Exit;
    end;
    // Status (FSEQ/FSAND/FSOR) and MAC (FMEQ/FMAND/FMOR) reads where a
    // scheduled run says where the flags they see are.
    if (FEmitMACSrc >= 0) and (Group in [$14, $16, $17, $18, $1A, $1B]) then
    begin
      if It = 0 then
        Exit;
      var Imm12 := Integer(((Op shr 10) and $800) or (Op and $7FF));
      if Group in [$14, $16, $17] then
        J.Move(jw32, JT0, JMem(jrSelf, FEmitStatusSrc))
      else
      begin
        J.Move(jw32, JT0, JMem(jrSelf, FEmitMACSrc));
        J.Move(jw32, JT1, JMem(jrS3, Is_ * 4));
      end;
      case Group of
        $14, $18:
          begin
            var Differ := J.NewLabel;
            if Group = $14 then
              J.Alu(jaAnd, jw32, JT0, JImm($FFF))
            else
            begin
              J.Alu(jaXor, jw32, JT0, JT1);
              J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
            end;
            J.Move(jw32, JT2, JImm(0));
            if Group = $14 then
              J.Branch(jcNe, jw32, JT0, JImm(Imm12), Differ)
            else
              J.Branch(jcNe, jw32, JT0, JImm(0), Differ);
            J.Move(jw32, JT2, JImm(1));
            J.Bind(Differ);
            J.Move(jw32, JMem(jrS3, It * 4), JT2);
            Exit;
          end;
        $16:
          J.Alu(jaAnd, jw32, JT0, JImm(Imm12));
        $17:
          begin
            J.Alu(jaOr, jw32, JT0, JImm(Imm12));
            J.Alu(jaAnd, jw32, JT0, JImm($FFF));
          end;
        $1A:
          begin
            J.Alu(jaAnd, jw32, JT0, JT1);
            J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
          end;
        $1B:
          begin
            J.Alu(jaOr, jw32, JT0, JT1);
            J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
          end;
      end;
      J.Move(jw32, JMem(jrS3, It * 4), JT0);
      Exit;
    end;
    Exit(False);
  end;
  if (Op and $3F) < $3C then
    Exit(False);
  var Index := ((Op shr 4) and $7C) or (Op and 3);
  var Fs := Integer((Op shr 11) and 31);
  var Ft := Integer((Op shr 16) and 31);
  var Mask := (Op shr 21) and $F;
  case Index of
    $30, $31: // MOVE, MR32 (nothing written for VF00 or no fields: the lower NOP is MOVE)
      EmitLowerStore(Ft, Mask, JMem(jrS0, Fs * 16), Index = $31);
    $34..$37, $3E, $3F: // LQI/LQD/SQI/SQD, ILWR/ISWR
      begin
        if (Index in [$34, $35]) and CanIndexedQuadword(Mask) then
        begin
          var Transfer := FBlockMap.EmitTransfer;
          if Index = $34 then
            EmitIndexedQuadword(Ft, Is_, Transfer.Offset, False, not Transfer.Deferred)
          else
            EmitIndexedQuadword(Fs, It, Transfer.Offset, True, not Transfer.Deferred);
          Exit;
        end;
        var Base := Is_;
        if Index in [$35, $37] then
          Base := It;
        J.Move(jw32, JT2, JMem(jrS3, Base * 4));
        if (Index in [$36, $37]) and (Base <> 0) then
        begin
          J.Alu(jaSub, jw32, JT2, JImm(1));
          J.Alu(jaAnd, jw32, JT2, JImm($FFFF));
          J.Move(jw32, JMem(jrS3, Base * 4), JT2);
        end;
        EmitDataAddress(jrT2, JS2);
        if Index in [$34, $36] then
        begin
          EmitLowerStore(Ft, Mask, JMem(jrT2, 0), False)
        end
        else if Index = $3E then
        begin
          if It > 0 then
            for var K := 0 to 3 do
              if (Mask and FieldBit(K)) <> 0 then
              begin
                J.LoadLow16(jrT0, JMem(jrT2, K * 4));
                J.Move(jw32, JMem(jrS3, It * 4), JT0);
                Break;
              end;
        end
        else
        begin
          if Index = $3F then
          begin
            J.LoadLow16(jrT0, JMem(jrS3, It * 4));
          end;
          for var K := 0 to 3 do
            if (Mask and FieldBit(K)) <> 0 then
            begin
              if Index <> $3F then
                J.Move(jw32, JT0, JMem(jrS0, Fs * 16 + K * 4));
              J.Move(jw32, JMem(jrT2, K * 4), JT0);
            end;
        end;
        if (Index in [$34, $35]) and (Base <> 0) then
        begin
          J.Move(jw32, JT0, JMem(jrS3, Base * 4));
          J.Alu(jaAdd, jw32, JT0, JImm(1));
          J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
          J.Move(jw32, JMem(jrS3, Base * 4), JT0);
        end;
      end;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
      $38, $3A: // DIV / RSQRT: the fields are fixed in this decoded pair
      begin
        if not FVectorMemorySafe or (Group <> $40) or ((Index = $38) and (FIndex <> 1))
          or ((Index = $3A) and (FIndex <> 0)) then
          Exit(False);

        // A prepared DIV only clears I/D. The deferred MAC groups affect
        // different status bits and can stay pending until the next observer.
        var Prepared := FEmitPrepared and (FEmitStageQuotient <> 0);
        if not Prepared then
        begin
          EmitLazyFlush;
          J.Move(jw32, M(@FLowerReg), JImm(-1));
        end;
        var Prior := FBlockMap.EmitTransfer.PriorQuotient;
        if Prepared and (Prior < 0) then
        begin
          // Status events still see I/D cleared at this issue.
          J.Alu(jaAnd, jw32, M(@S.Status), JImm(Int64(Cardinal($FFFFFFCF))));
          Exit;
        end;
        if Prepared and (Prior > 0) then
        begin
          J.Move(jw32, JT0, StageAddress(@FBlockMap.StagedQuotients[Prior - 1]));
          J.Move(jw32, M(@S.Q), JT0);
        end
        else if not Prepared or (FEmitPriorQ < 0) then
        begin
          var Ready := J.NewLabel;
          J.Branch(jcLe, jw32, M(@S.QDelay), JImm(0), Ready);
          J.Move(jw32, JT0, M(@S.PendingQ));
          J.Move(jw32, M(@S.Q), JT0);
          if not Prepared then
            J.Move(jw32, M(@S.QDelay), JImm(0));
          J.Bind(Ready);
        end
        else if FEmitPriorQ > 0 then
        begin
          J.Move(jw32, JT0, M(@S.PendingQ));
          J.Move(jw32, M(@S.Q), JT0);
        end;
        J.Alu(jaAnd, jw32, M(@S.Status), JImm(Int64(Cardinal($FFFFFFCF))));
        var QuotientDone: TJitLabel := -1;
        if FEmitStageQuotient <> 0 then
        begin
          var Original := J.NewLabel;
          QuotientDone := J.NewLabel;
          if not Prepared then
          begin
            J.Move(jw64, JT1, JImm(Int64(NativeUInt(@FBlockMap.StagedQuotientValid))));
            J.Branch(jcEq, jw8, JMem(jrT1, 0), JImm(0), Original);
          end;
          J.Move(jw32, JT0, StageAddress(@FBlockMap.StagedQuotients[FEmitStageQuotient - 1]));
          if not Prepared then
          begin
            J.Jump(QuotientDone);
            J.Bind(Original);
          end;
        end;
        if not Prepared then
        begin
          var Routine: Pointer := @VUScalarQuotient;
          if Index = $3A then
            Routine := @VUScalarRootQuotient;
          J.Call(
            Routine,
            [
              JAddr(jrS0, Fs * 16 + Integer((Op shr 21) and 3) * 4),
              JAddr(jrS0, Ft * 16 + Integer((Op shr 23) and 3) * 4),
              JAddr(jrSelf, M(@S.Status).Disp)
            ]
          );
          if FEmitStageQuotient <> 0 then
            J.Bind(QuotientDone);
        end;
        J.Move(jw32, M(@S.PendingQ), JT0);
        J.Move(jw32, M(@S.QDelay), JImm(DividerLatency(Op, 0)));
      end;
{$ENDIF}
      $3C: // MTIR
      if It > 0 then
      begin
        J.LoadLow16(jrT0, JMem(jrS0, Fs * 16 + Integer((Op shr 21) and 3) * 4));
        J.Move(jw32, JMem(jrS3, It * 4), JT0);
      end;
    $42, $43: // RINIT, RXOR
      begin
        KeepFlushRegister(Fs);
        J.Move(jw32, JT0, JMem(jrS0, Fs * 16 + Integer((Op shr 21) and 3) * 4));
        if Index = $43 then
          J.Alu(jaXor, jw32, JT0, M(@S.R));
        J.Alu(jaAnd, jw32, JT0, JImm($7FFFFF));
        J.Alu(jaOr, jw32, JT0, JImm($3F800000));
        J.Move(jw32, M(@S.R), JT0);
      end;
    $3D, $40, $41, $64: // MFIR, RNEXT, RGET, MFP
      begin
        case Index of
          $3D:
            begin
              J.Move(jw32, JT0, JMem(jrS3, Is_ * 4));
              J.Shift(jsShl, jw32, jrT0, 16);
              J.Shift(jsSar, jw32, jrT0, 16);
            end;
          $40, $41:
            begin
              var Step := FBlockMap.EmitTransfer.RandomStep;
              if Step <> 0 then
              begin
                J.Move(jw32, JT0, StageAddress(@FBlockMap.StagedRandom));
                if Step < 5 then
                  J.Shift(jsShr, jw32, jrT0, 5 - Step);
                J.Alu(jaAnd, jw32, JT0, JImm($7FFFFF));
                J.Alu(jaOr, jw32, JT0, JImm($3F800000));
                J.Move(jw32, M(@S.R), JT0);
              end
              else if Index = $41 then
                J.Move(jw32, JT0, M(@S.R))
              else
              begin
                // RNEXT advances even with an empty mask or a VF00 target.
                J.Move(jw32, JT0, M(@S.R));
                J.Move(jw32, JT1, JT0);
                J.Move(jw32, JT2, JT0);
                J.Shift(jsShr, jw32, jrT1, 4);
                J.Shift(jsShr, jw32, jrT2, 22);
                J.Alu(jaXor, jw32, JT1, JT2);
                J.Alu(jaAnd, jw32, JT1, JImm(1));
                J.Shift(jsShl, jw32, jrT0, 1);
                J.Alu(jaAnd, jw32, JT0, JImm($7FFFFF));
                J.Alu(jaOr, jw32, JT0, JT1);
                J.Alu(jaOr, jw32, JT0, JImm($3F800000));
                J.Move(jw32, M(@S.R), JT0);
              end;
            end;
          $64:
            J.Move(jw32, JT0, M(@S.P));
        end;
        // Write the lower fields before committing the paired upper result.
        FLowerDirect := True;
        KeepForget(Ft);
        if Ft > 0 then
          for var K := 0 to 3 do
            if (Mask and FieldBit(K)) <> 0 then
              J.Move(jw32, JMem(jrS0, Ft * 16 + K * 4), JT0);
      end;
    $72, $73: // ELENG, ERLENG
      begin
        if (FIndex <> 1) or not FVectorMemorySafe or (Group <> $40) then
          Exit(False);
      // Keep the helper boundary: upper operands/results and pending MAC
      // events have the same visibility as in LowerSpecial.
        EmitLazyFlush;
        J.Move(jw32, M(@FLowerReg), JImm(-1));
        if Index = $72 then
          J.Call(@EFULength, [JAddr(jrS0, Fs * 16)])
        else
          J.Call(@EFUInverseLength, [JAddr(jrS0, Fs * 16)]);
        J.Move(jw32, M(@S.PendingP), JT0);
        J.Move(jw32, M(@S.PDelay), JImm(12));
      end;
    $68, $69: // XTOP, XITOP
      if It > 0 then
      begin
        J.Move(jw32, JT0, JMem(jrS3, (26 + Integer(Index - $68)) * 4));
        J.Move(jw32, JMem(jrS3, It * 4), JT0);
      end;
    $3B, $7B: // WAITQ, WAITP: a scheduled run lands Q/P before the pair
      if FEmitPC < 0 then
        Exit(False);
  else
    Exit(False);
  end;
end;

function TPS2VUCore.CanIndexedQuadword(Mask: Cardinal): Boolean;
begin
  Result := (Mask = $F) and (FIndex = 1) and (FDataMask = $3FFF) and FVectorMemorySafe and FJit.HasVectors;
end;

// A full indexed store can read the old VF directly from a kept slot.
function TPS2VUCore.RetainedIndexedStore(const P: TPS2VUPair): Boolean;
begin
  Result := ((P.Upper and $80000000) = 0) and CanIndexedQuadword((P.Lower shr 21) and 15)
    and (((P.Lower shr 25) = $01) or ((P.Lower and $FFE007FF) = $81E0037D));
end;

// The disjoint full transfer has no intervening observation. Both
// halves have read their inputs, jv0 still holds any paired upper result.
procedure TPS2VUCore.EmitIndexedQuadword(Reg, Base, Disp: Integer; Store, Increment: Boolean);
var
  J: TJitAsm;

  procedure LoadSource;
  begin
    var Slot := FKeptSlot[Reg];
    if FKeepWriteBack and (Slot >= 0) then
    begin
      Inc(FKeepClock);
      FKeptUse[Slot] := FKeepClock;
      J.VectorTake(jv2, Slot);
    end
    else
      J.VectorLoad(jv2, JMem(jrS0, Reg * 16));
  end;

begin
  J := FJit;
  var Stream := FBlockMap.EmitTransfer.Kept;
  if Stream in [vpiLinear, vpiLinearLoad, vpiExtraStore] then
  begin
    if Stream = vpiLinearLoad then
    begin
      // Only the address is hoisted. An earlier SQI may write this quad.
      FLowerDirect := True;
      KeepForget(Reg);
      if FBlockMap.EmitTransfer.ForwardQuad then
        J.VectorLoad(jv3, JMem(jrT5, Disp * 16))
      else
      begin
        J.VectorLoad(jv2, JMem(jrT5, Disp * 16));
        J.VectorStore(JMem(jrS0, Reg * 16), jv2);
      end;
    end
    else if FBlockMap.EmitTransfer.ForwardQuad then
      J.VectorStore(JMem(jrS4, Disp * 16), jv3)
    else
    begin
      LoadSource;
      if Stream = vpiExtraStore then
        J.VectorStore(JMem(jrT4, Disp * 16), jv2)
      else
        J.VectorStore(JMem(jrS4, Disp * 16), jv2);
    end;
    if Increment then
    begin
      J.Move(jw32, JT0, JMem(jrS3, Base * 4));
      J.Alu(jaAdd, jw32, JT0, JImm(Disp + 1));
      J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
      J.Move(jw32, JMem(jrS3, Base * 4), JT0);
    end;
    Exit;
  end;
  if not Store then
  begin
    FLowerDirect := True;
    if Reg > 0 then
      KeepForget(Reg);
  end;
  if not Store and (Reg = 0) and (not Increment or (Base = 0)) then
    Exit;
  var Kept := Increment and (Stream <> vpiNone);
  var IndexValue := jrT0;
  if Kept then
  begin
    IndexValue := jrS4;
    if Stream = vpiFirst then
      J.Move(jw32, JS4, JMem(jrS3, Base * 4));
  end
  else
    J.Move(jw32, JT0, JMem(jrS3, Base * 4));
  if Disp <> 0 then
    J.Alu(jaAdd, jw32, JT0, JImm(Disp));
  if Store or (Reg > 0) then
  begin
    var Address := jrT0;
    if Kept then
      J.Move(jw32, JT0, JS4)
    else if Increment and (Base <> 0) then
    begin
      J.Move(jw32, JT2, JT0);
      Address := jrT2;
    end;
    // Wrap at the unit's own data size, then double the index for the
    // backend's scaled eight-byte addressing.
    J.Alu(jaAnd, jw32, JReg(Address), JImm(FDataMask shr 4));
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
    if (FIndex = 1) and PS2VectorAVX2 then
      J.StoreIndexedByte(jrSelf, Address, Integer(NativeInt(@FTouched) - NativeInt(Self)), 1);
{$ENDIF}
    J.Shift(jsShl, jw32, Address, 1);
    if Store then
    begin
      LoadSource;
      J.VectorStoreIndexed(jrS2, Address, jv2);
    end
    else
    begin
      J.VectorLoadIndexed(jv2, jrS2, Address);
      J.VectorStore(JMem(jrS0, Reg * 16), jv2);
    end;
  end;
  // No alias can change the VI during the transfer. Keep the original
  // value until the postincrement, including its original 16-bit wrap.
  if Increment and (Base <> 0) then
  begin
    J.Alu(jaAdd, jw32, JReg(IndexValue), JImm(1));
    // Address selection uses ten bits. Defer the sixteen-bit wrap until
    // the final canonical write, or an intervening kick observation.
    if not Kept or (Stream = vpiLast) then
    begin
      J.Alu(jaAnd, jw32, JReg(IndexValue), JImm($FFFF));
      J.Move(jw32, JMem(jrS3, Base * 4), JReg(IndexValue));
    end;
  end;
end;

// A lower half's VF result (Mask's fields of the 16 bytes at Src, rotated one
// field for MR32) straight to VF[Ft] rather than staged for EmitCommit. Both
// halves have read their operands by then, and the upper result, still
// staged, commits after it, winning shared fields. (Every field is read
// before any is written.)
procedure TPS2VUCore.EmitLowerStore(Ft: Integer; Mask: Cardinal; const Src: TJitOp; Rotate: Boolean);
const
  Temps: array[0..3] of TJitReg = (jrT0, jrT1, jrT4, jrT5);
var
  Widths: array[0..3] of TJitWidth;
  Lanes: array[0..3] of Integer;
begin
  var J := FJit;
  FLowerDirect := True;
  if (Ft <= 0) or (Mask = 0) then
    Exit;
  KeepForget(Ft);
  var Count := 0;
  var K := 0;
  while K < 4 do
  begin
    if (Mask and FieldBit(K)) = 0 then
    begin
      Inc(K);
      Continue;
    end;
    Lanes[Count] := K;
    if not Rotate and not Odd(K) and ((Mask and FieldBit(K + 1)) <> 0) then
    begin
      Widths[Count] := jw64;
      J.Move(jw64, JReg(Temps[Count]), JMem(Src.Reg, Src.Disp + K * 4));
      Inc(K, 2);
    end
    else
    begin
      var C := K;
      if Rotate then
        C := (K + 1) and 3;
      Widths[Count] := jw32;
      J.Move(jw32, JReg(Temps[Count]), JMem(Src.Reg, Src.Disp + C * 4));
      Inc(K);
    end;
    Inc(Count);
  end;
  for var N := 0 to Count - 1 do
    J.Move(Widths[N], JMem(jrS0, Ft * 16 + Lanes[N] * 4), JReg(Temps[N]));
end;

// In a scheduled run, kept vector registers (see TJitAsm.VectorKeep) hold
// copies of the VF registers and ACC it read or wrote last, so that reading
// them again takes no load, nor waits for the store before it. Native
// vector-only VU1 pairs may defer VF and ACC stores until a memory observation,
// eviction or body exit; all other paths retain the canonical register file.
// Count: the slots (0: none).
function TPS2VUCore.VectorWriteBackPair(const P: TPS2VUPair): Boolean;
begin
  Result := False;
  if (FKeepCount = 0) or (FIndex <> 1) or not FVectorMemorySafe
    or not PS2VectorAVX512 or (PS2RegisterMathNative(vrmAdd) = nil)
    or ((P.Upper and $7E000000) <> 0) or not VectorLowerNoCall(P.Lower, P.Upper) then
    Exit;
  if ((P.Upper and $80000000) = 0)
    and (((P.Lower shr 25) in [$01, $05])
    or (((P.Lower and $8000003C) = $8000003C)
    and ((((P.Lower shr 4) and $7C) or (P.Lower and 3)) in [$35, $37, $3F]))) then
    if not RetainedIndexedStore(P) then
      Exit; // Other stores still require their canonical operands.
  var F := P.Upper and $3F;
  if F < $3C then
  begin
    if F in [$10..$17, $1D, $1F, $2B, $2F] then
      Exit(PS2RegisterSelectNative(F in [$10..$13, $1D, $2B]) <> nil);
    Exit(F <= $2E);
  end;
  F := ((P.Upper shr 4) and $7C) or (P.Upper and 3);
  if F in [$10..$17] then
  begin
    var Native, Model, Params: Pointer;
    Exit(PS2RegisterFixed(F, Native, Model, Params));
  end;
  Result := F in [$00..$0F, $18..$1C, $1E, $20..$2A, $2C..$2F];
end;

procedure TPS2VUCore.KeepFlushSlot(Slot: Integer);
begin
  var Bit := Cardinal(1) shl Slot;
  if (FKeepDirty and Bit) <> 0 then
  begin
    FJit.VectorStoreKept(VFOperand(FKeptReg[Slot]), Slot);
    FKeepDirty := FKeepDirty and not Bit;
  end;
end;

procedure TPS2VUCore.KeepFlushRegister(Reg: Integer);
begin
  if (FKeepDirty = 0) or (Reg < 0) or (Reg > 32) then
    Exit;
  var Slot := FKeptSlot[Reg];
  if Slot >= 0 then
    KeepFlushSlot(Slot);
end;

procedure TPS2VUCore.KeepFlush(Registers: UInt64);
begin
  if FKeepDirty = 0 then
    Exit;
  for var Slot := 0 to FKeepCount - 1 do
    if ((FKeepDirty and (Cardinal(1) shl Slot)) <> 0)
      and ((Registers and (UInt64(1) shl FKeptReg[Slot])) <> 0) then
      KeepFlushSlot(Slot);
end;

// VF00 is never a guest destination. Reserve the first ABI-stable
// slot for its actual bits, even when only a later body reads it.
procedure TPS2VUCore.EmitFrameZero;
begin
  if FBlockMap.PinZero then
  begin
    FJit.VectorLoad(jv3, JMem(jrS0, 0));
    FJit.VectorKeep(0, jv3);
  end;
end;

procedure TPS2VUCore.KeepStart(Count: Integer);
begin
  KeepFlush;
  FKeepWriteBack := False;
  FKeepCount := Min(Count, Length(FKeptReg));
  FKeepClock := 0;
  for var K := 0 to High(FKeptReg) do
    FKeptReg[K] := -1;
  for var R := 0 to High(FKeptSlot) do
    FKeptSlot[R] := -1;
  if (FKeepCount > 1) and (FBlockMap <> nil) and FBlockMap.PinZero then
  begin
    FKeptReg[0] := 0;
    FKeptSlot[0] := 0;
  end;
end;

procedure TPS2VUCore.KeepStableOnly;
begin
  var Stable := FJit.VectorStableKeepCount;
  if FKeepCount <= Stable then
    Exit;
  for var Slot := Stable to FKeepCount - 1 do
    if FKeptReg[Slot] >= 0 then
    begin
      KeepFlushSlot(Slot);
      FKeptSlot[FKeptReg[Slot]] := -1;
      FKeptReg[Slot] := -1;
    end;
  FKeepCount := Stable;
end;

procedure TPS2VUCore.KeepForget(Reg: Integer);
begin
  if (Reg <= 0) or (Reg > High(FKeptSlot)) then
    Exit;
  var Slot := FKeptSlot[Reg];
  if Slot < 0 then
    Exit;
  KeepFlushSlot(Slot);
  FKeptSlot[Reg] := -1;
  FKeptReg[Slot] := -1;
end;

// Reg's slot: its own, else a free one or the least recently used.
function TPS2VUCore.KeepSlot(Reg: Integer): Integer;
begin
  Result := FKeptSlot[Reg];
  if Result < 0 then
  begin
    var First := Ord(FBlockMap.PinZero and (FKeepCount > 1));
    for var K := First to FKeepCount - 1 do
      if FKeptReg[K] < 0 then
      begin
        Result := K;
        Break;
      end;
    if Result < 0 then
    begin
      Result := First;
      for var K := First + 1 to FKeepCount - 1 do
        if FKeptUse[K] < FKeptUse[Result] then
          Result := K;
      KeepFlushSlot(Result);
      FKeptSlot[FKeptReg[Result]] := -1;
    end;
    FKeptReg[Result] := Reg;
    FKeptSlot[Reg] := Result;
  end;
  Inc(FKeepClock);
  FKeptUse[Result] := FKeepClock;
end;

// VF[Reg] in memory (32: ACC).
function TPS2VUCore.VFOperand(Reg: Integer): TJitOp;
begin
  if Reg = 32 then
    Result := JMem(jrSelf, Integer(NativeInt(@S.ACC) - NativeInt(Self)))
  else
    Result := JMem(jrS0, Reg * 16);
end;

procedure TPS2VUCore.EmitLoadVF(Dst: TJitVector; Reg: Integer);
begin
  var J := FJit;
  if (Dst = jv0) and (Reg <> 0) and (Reg = FForwardVF) then
  begin
    FForwardVF := 0;
    Exit;
  end;
  if FKeepCount = 0 then
  begin
    J.VectorLoad(Dst, VFOperand(Reg));
    Exit;
  end;
  var Slot := FKeptSlot[Reg];
  if Slot >= 0 then
  begin
    Inc(FKeepClock);
    FKeptUse[Slot] := FKeepClock;
    J.VectorTake(Dst, Slot);
  end
  else
  begin
    J.VectorLoad(Dst, VFOperand(Reg));
    J.VectorKeep(KeepSlot(Reg), Dst);
  end;
end;

// Src's lanes in Lanes (bit K: lane K) to VF[Reg] (32: ACC), its copy the
// whole new value. (Src not jv1, which it may change.)
procedure TPS2VUCore.EmitStoreVF(Reg: Integer; Src: TJitVector; Lanes: Byte);
begin
  var J := FJit;
  var Target := VFOperand(Reg);
  if FKeepCount = 0 then
  begin
    J.VectorStore(Target, Src, Lanes);
    Exit;
  end;
  if Lanes <> 15 then
  begin
    var Slot := FKeptSlot[Reg];
    if Slot >= 0 then
      J.VectorTake(jv1, Slot)
    else
      J.VectorLoad(jv1, Target);
    J.VectorBlend(jv1, Src, Lanes);
    Src := jv1;
  end;
  var Slot := KeepSlot(Reg);
  var Bit := Cardinal(1) shl Slot;
  if (Reg = FReplaceVF) and (Lanes = 15) and (Src = jv0) then
    FForwardVF := Reg
  else if FKeepWriteBack then
    FKeepDirty := FKeepDirty or Bit
  else
  begin
    J.VectorStore(Target, Src);
    FKeepDirty := FKeepDirty and not Bit;
  end;
  J.VectorKeep(Slot, Src);
end;

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
const
  ClipPairs: array[0..7] of Cardinal = (0, 0, 1, 1, 2, 2, 3, 3);
  ClipSigns: array[0..7] of Cardinal = (0, $80000000, 0, $80000000, 0, $80000000, 0, $80000000);
  ClipMagnitude: Cardinal = $7FFFFFFF;
  ClipZero: Cardinal = $007FFFFF;

// For CLIP with identical operands all four fields are inputs. Flip
// alternate signs so a signed comparison yields the six bits in order.
// Neither copy of W can exceed its own magnitude.
function ClipSelfAVX2(V: PPS2Reg128; History, Bits: PCardinal): Cardinal;
asm
        .       NOFRAME
        vmovdqu xmm0, [rcx]
        vmovdqu ymm2, [rip + ClipPairs]
        vpbroadcastd ymm1, [rcx + 12]
        vpbroadcastd ymm3, [rip + ClipMagnitude]
        vpbroadcastd ymm4, [rip + ClipZero]
        vpermd  ymm0, ymm2, ymm0
        vpand   ymm1, ymm1, ymm3
        vpmaxud ymm1, ymm1, ymm4
        vpxor   ymm0, ymm0, [rip + ClipSigns]
        vpcmpgtd ymm0, ymm0, ymm1
        mov     eax, [rdx]
        shl     eax, 6
        and     eax, $FFFFFF
        vmovmskps ecx, ymm0
        mov     [r8], ecx
        or      eax, ecx
        vzeroupper
end;
{$ENDIF}

procedure TPS2VUCore.EmitPair(const P: TPS2VUPair; ReuseAddress: Boolean; AddressReg: TJitReg);
begin
  var J := FJit;
  FEmitVectorResult := False;
  FLowerDirect := False;
  FAllowVectorResult := False;

  FAllowVectorResult := FVectorMemorySafe and J.HasVectors and (PS2RegisterMathNative(vrmAdd) <> nil);

  // A lower half calling a helper (which may change every vector register)
  // takes a register result from memory.
  var Spill :=
    not (VectorLowerNoCall(P.Lower, P.Upper)
    or (FEmitPrepared and (FEmitStageQuotient <> 0))
    or ((FEmitMACSrc >= 0) and ((P.Lower and $80000000) = 0) and ((P.Lower shr 25) in [$14, $16..$18, $1A, $1B])));
  ProfileMark('upper');
  // Arithmetic calls the PS2 SIMD routines directly, without dispatching
  // an upper opcode on each visit. Both halves still read before commits.
  var U := P.Upper;
  var Funct := U and $3F;
  var Special := ((U shr 4) and $7C) or (U and 3);
  var IsAbs := (Funct >= $3C) and (Special = $1D);
  var IsMax := (Funct in [$10..$13, $1D, $2B]);
  var IsMin := (Funct in [$14..$17, $1F, $2F]);
  if EmitUpper(U) then
  begin
    // Upper arithmetic and NOP are fully accounted for.
    if FEmitVectorResult and Spill then
    begin
      J.VectorStore(JMem(jrSelf, Integer(NativeInt(@FUpperValue) - NativeInt(Self))), jv0);
      FEmitVectorResult := False;
    end;
  end
  else if (Funct >= $3C) and (Special in [$10..$17]) then
  begin
    var Fs := Integer((U shr 11) and 31);
    var Ft := Integer((U shr 16) and 31);
    var Shift := 0;
    case Special and 3 of
      1:
        Shift := 4;
      2:
        Shift := 12;
      3:
        Shift := 15;
    end;
    var Value := JAddr(jrSelf, Integer(NativeInt(@FUpperValue) - NativeInt(Self)));
    if Special < $14 then
      J.Call(@PS2Itof4, [JAddr(jrS0, Fs * 16), JImm(Shift), Value])
    else
      J.Call(@PS2Ftoi4, [JAddr(jrS0, Fs * 16), JImm(Shift), Value]);
    J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FUpperReg) - NativeInt(Self))), JImm(Ft));
    J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FUpperMask) - NativeInt(Self))), JImm((U shr 21) and 15));
  end
  else if (Funct >= $3C) and (Special = $1F) then
  begin
    var Fs := Integer((U shr 11) and 31);
    var Ft := Integer((U shr 16) and 31);
    var Clip := Integer(NativeInt(@S.Clip) - NativeInt(Self));
    var Count := Integer(NativeInt(@S.ClipQCount) - NativeInt(Self));
    var Bits := Integer(NativeInt(@FJitClip) - NativeInt(Self));
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
    if (Fs = Ft) and (FIndex = 1) and FVectorMemorySafe and PS2VectorAVX2 then
      J.Call(@ClipSelfAVX2, [JAddr(jrS0, Fs * 16), JAddr(jrSelf, Clip), JAddr(jrSelf, Bits)])
    else
{$ENDIF}
    begin
      J.Call(@PS2Clip3, [JAddr(jrS0, Fs * 16), JAddr(jrS0, Ft * 16), JAddr(jrSelf, Bits)]);
      J.Move(jw32, JT0, JMem(jrSelf, Clip));
      J.Shift(jsShl, jw32, jrT0, 6);
      J.Alu(jaOr, jw32, JT0, JMem(jrSelf, Bits));
      J.Alu(jaAnd, jw32, JT0, JImm($FFFFFF));
    end;
    J.Move(jw32, JMem(jrSelf, Clip), JT0);
    if FEmitClipSlot >= 0 then
    begin
      // In a scheduled run: the result and when it lands, for FinishFastFlags.
      J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FJitClipEvents[FEmitClipSlot].Value) - NativeInt(Self))), JT0);
      J.Move(jw64, JT3, JS1);
      J.Alu(jaAdd, jw64, JT3, JImm(FEmitClipIssue + 4));
      J.Move(jw64, JMem(jrSelf, Integer(NativeInt(@FJitClipEvents[FEmitClipSlot].Ready) - NativeInt(Self))), JT3);
    end
    else
    begin
      // The same four-cycle queue as the flags.
      var Full := J.NewLabel;
      J.Move(jw32, JT1, JMem(jrSelf, Count));
      J.Branch(jcGe, jw32, JT1, JImm(4), Full);
      J.Move(jw64, JT2, JT1);
      J.Shift(jsShl, jw64, jrT2, 2);
      J.Alu(jaAdd, jw64, JT2, JSelf);
      J.Move(jw32, JMem(jrT2, Integer(NativeInt(@S.ClipQValue[0]) - NativeInt(Self))), JT0);
      J.Move(jw64, JT3, JMem(jrSelf, Integer(NativeInt(@S.Cycles) - NativeInt(Self))));
      J.Alu(jaAdd, jw64, JT3, JImm(4));
      J.Shift(jsShl, jw32, jrT1, 3);
      J.Move(jw64, JT2, JSelf);
      J.Alu(jaAdd, jw64, JT2, JT1);
      J.Move(jw64, JMem(jrT2, Integer(NativeInt(@S.ClipQReady[0]) - NativeInt(Self))), JT3);
      J.Alu(jaAdd, jw32, JMem(jrSelf, Count), JImm(1));
      J.Bind(Full);
    end;
  end
  else if IsAbs or IsMax or IsMin then
  begin
    var Fs := Integer((U shr 11) and 31);
    var Ft := Integer((U shr 16) and 31);
    var Target := Integer((U shr 6) and 31);
    if IsAbs then
      Target := Ft;
    J.Move(jw64, JT6, JMem(jrSelf, Integer(NativeInt(@FVF) - NativeInt(Self))));
    for var K := 0 to 3 do
    begin
      J.Move(jw32, JT0, JMem(jrT6, Fs * 16 + K * 4));
      if IsAbs then
        J.Alu(jaAnd, jw32, JT0, JImm($7FFFFFFF))
      else
      begin
        if Funct in [$1D, $1F] then
          J.Move(jw32, JT1, JMem(jrSelf, Integer(NativeInt(@S.I) - NativeInt(Self))))
        else if Funct in [$2B, $2F] then
          J.Move(jw32, JT1, JMem(jrT6, Ft * 16 + K * 4))
        else
          J.Move(jw32, JT1, JMem(jrT6, Ft * 16 + Integer(U and 3) * 4));
        // PS2FloatKey: invert the magnitude of negative values, retaining
        // their sign bit. Signed comparison also distinguishes -0 from +0.
        J.Move(jw32, JT2, JT0);
        J.Move(jw32, JT3, JT1);
        var PositiveA := J.NewLabel;
        var PositiveB := J.NewLabel;
        var Selected := J.NewLabel;
        J.Branch(jcGe, jw32, JT2, JImm(0), PositiveA);
        J.Alu(jaXor, jw32, JT2, JImm($7FFFFFFF));
        J.Bind(PositiveA);
        J.Branch(jcGe, jw32, JT3, JImm(0), PositiveB);
        J.Alu(jaXor, jw32, JT3, JImm($7FFFFFFF));
        J.Bind(PositiveB);
        if IsMax then
          J.Branch(jcGe, jw32, JT2, JT3, Selected)
        else
          J.Branch(jcLe, jw32, JT2, JT3, Selected);
        J.Move(jw32, JT0, JT1);
        J.Bind(Selected);
      end;
      J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FUpperValue) - NativeInt(Self)) + K * 4), JT0);
    end;
    J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FUpperReg) - NativeInt(Self))), JImm(Target));
    J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@FUpperMask) - NativeInt(Self))), JImm((U shr 21) and 15));
  end
  else if not ((Funct >= $3C) and (Special = $2F)) then
  begin
    // (The helper works out the status from S.Status: an event it makes is
    // not lazy, see EmitBody.)
    EmitLazyFlush;
    J.Call(@TPS2VUCore.Upper, [JSelf, JImm(U), JImm(1)]);
  end;
  ProfileMark('lower');
  if (U and $80000000) <> 0 then
    J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@S.I) - NativeInt(Self))), JImm(P.Lower))
  else
  begin
    var Op := P.Lower;
    if EmitLower(Op) then
      Exit;
    var IntegerOp := DecodeIntegerLower(Op);
    var D := IntegerOp.Dest;
    var Is_ := IntegerOp.SourceA;
    var It := IntegerOp.SourceB;
    if D > 0 then
    begin
      var VIBase := jrT2;
      if (FIndex = 1) and FVectorMemorySafe then
        VIBase := jrS3
      else
        J.Move(jw64, JT2, JMem(jrSelf, Integer(NativeInt(@FVI) - NativeInt(Self))));
      J.Move(jw32, JT0, JMem(VIBase, Is_ * 4));
      if IntegerOp.Immediate then
        J.Alu(IntegerOp.Alu, jw32, JT0, JImm(IntegerOp.Imm))
      else
        J.Alu(IntegerOp.Alu, jw32, JT0, JMem(VIBase, It * 4));
      if IntegerOp.Truncate16 then
        J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
      J.Move(jw32, JMem(VIBase, D * 4), JT0);
    end
    else if (D < 0) and ((Op shr 25) in [$00, $01, $04, $05]) then
    begin
      var Kind := Op shr 25;
      // (LQ to VF00 or of no fields, SQ/ISW of no fields, ILW to VI00: no
      // effect at all.)
      if ((Kind = $00) and ((((Op shr 16) and 31) = 0) or (((Op shr 21) and 15) = 0)))
        or ((Kind in [$01, $05]) and (((Op shr 21) and 15) = 0))
        or ((Kind = $04) and (It = 0)) then
        Exit;
      var Base := Is_;
      if Kind = $01 then
        Base := It;
      var Imm11 := Integer(Op and $7FF);
      if Imm11 >= $400 then
        Dec(Imm11, $800);
      var Full := ((Op shr 21) and 15) = $F;
      if (Kind in [$00, $01]) and Full and FVectorMemorySafe and J.HasVectors
        and (((FIndex = 0) and (FDataMask = $FFF)) or ((FIndex = 1) and (FDataMask = $3FFF))) then
      begin
        if Kind = $00 then
          EmitIndexedQuadword(Integer((Op shr 16) and 31), Base, Imm11, False, False)
        else
          EmitIndexedQuadword(Integer((Op shr 11) and 31), Base, Imm11, True, False);
        Exit;
      end;
      var VIBase := jrT2;
      if (FIndex = 1) and FVectorMemorySafe then
        VIBase := jrS3
      else
        J.Move(jw64, JT2, JMem(jrSelf, Integer(NativeInt(@FVI) - NativeInt(Self))));
      if not ReuseAddress then
      begin
        J.Move(jw32, JReg(AddressReg), JMem(VIBase, Base * 4));
        if Imm11 <> 0 then
          J.Alu(jaAdd, jw32, JReg(AddressReg), JImm(Imm11));
        if (FIndex = 1) and FVectorMemorySafe then
          EmitDataAddress(AddressReg, JS2)
        else
          EmitDataAddress(AddressReg, JMem(jrSelf, Integer(NativeInt(@FData) - NativeInt(Self))));
      end;
      var Mask := (Op shr 21) and 15;
      case Kind of
        $00:
          EmitLowerStore(Integer((Op shr 16) and 31), Mask, JMem(AddressReg, 0), False);
        $01:
          begin
          // Disjoint register and data memory: copy the old VF before
          // the upper result in jv0 commits. Partial masks keep lane stores.
            if (FIndex = 1) and (Mask = $F) and FVectorMemorySafe and J.HasVectors then
            begin
              J.VectorLoad(jv2, JMem(jrS0, Integer((Op shr 11) and 31) * 16));
              J.VectorStore(JMem(AddressReg, 0), jv2);
              Exit;
            end;
            var VFBase := jrT4;
            if (FIndex = 1) and FVectorMemorySafe then
              VFBase := jrS0
            else
              J.Move(jw64, JT4, JMem(jrSelf, Integer(NativeInt(@FVF) - NativeInt(Self))));
            for var K := 0 to 3 do
              if (Mask and (8 shr K)) <> 0 then
              begin
                J.Move(jw32, JT0, JMem(VFBase, Integer((Op shr 11) and 31) * 16 + K * 4));
                J.Move(jw32, JMem(AddressReg, K * 4), JT0);
              end;
          end;
        $04:
          if It <> 0 then
            for var K := 0 to 3 do
              if (Mask and (8 shr K)) <> 0 then
              begin
                J.LoadLow16(jrT0, JMem(AddressReg, K * 4));
                J.Move(jw32, JMem(VIBase, It * 4), JT0);
                Break;
              end;
        $05:
          begin
            J.LoadLow16(jrT0, JMem(VIBase, It * 4));
            for var K := 0 to 3 do
              if (Mask and (8 shr K)) <> 0 then
                J.Move(jw32, JMem(AddressReg, K * 4), JT0);
          end;
      end;
    end
    else if D < 0 then
    begin
      // (DIV/SQRT/RSQRT change S.Status.)
      EmitLazyFlush;
      J.Call(@TPS2VUCore.Lower, [JSelf, JImm(Op)]);
    end;
  end;
end;

procedure TPS2VUCore.Reset;
begin
  NoteCodeWritten;
  Inc(Touched);
  S := Default(TPS2VUState);
  FillChar(FReady, SizeOf(FReady), 0);
  FillChar(FReadyAny, SizeOf(FReadyAny), 0);
  FBlockMap.RestoredDeadline := 0;
  FKickPending := False;
  S.Q := $3F800000;
  S.R := $3F800000;
  FVF[0].UW[0] := 0;
  FVF[0].UW[1] := 0;
  FVF[0].UW[2] := 0;
  FVF[0].UW[3] := $3F800000;
end;

procedure TPS2VUCore.SetFlags(const R: TPS2Reg128; Dest: Cardinal; Flags: Cardinal);
begin
  // MAC: Z bits 0..3, S 4..7, U 8..11, O 12..15; bit 3 of each group is x.
  // Flags: bit K overflow and bit K + 4 underflow of field K.
  var M: Cardinal := 0;
  for var K := 0 to 3 do
    if (Dest and FieldBit(K)) <> 0 then
    begin
      var V := R.UW[K];
      var B := Cardinal(3 - K);
      if (V and $7FFFFFFF) = 0 then
        M := M or (Cardinal(1) shl B);
      if (V and $80000000) <> 0 then
        M := M or (Cardinal(1) shl (B + 4));
      if (Flags and (Cardinal(16) shl K)) <> 0 then
        M := M or (Cardinal(1) shl (B + 8));
      if (Flags and (Cardinal(1) shl K)) <> 0 then
        M := M or (Cardinal(1) shl (B + 12));
    end;
  S.MAC := M;
  var St := S.Status and $FF0;
  if (M and $F) <> 0 then
    St := St or 1;
  if (M and $F0) <> 0 then
    St := St or 2;
  if (M and $F00) <> 0 then
    St := St or 4;
  if (M and $F000) <> 0 then
    St := St or 8;
  St := St or ((St and $F) shl 6);
  S.Status := St;
end;

procedure TPS2VUCore.CommitVF(Reg: Integer; const V: TPS2Reg128; Dest: Cardinal);
begin
  if Reg = 0 then
    Exit;
  for var K := 0 to 3 do
    if (Dest and FieldBit(K)) <> 0 then
      FVF[Reg].UW[K] := V.UW[K];
end;

// Upper (FMAC) instruction: computes into FUpperValue/FUpperReg; the ACC
// forms write ACC directly at commit time (register 32).
procedure TPS2VUCore.Upper(Op: Cardinal; Micro: Boolean);
type
  TKind = (ukInvalid, ukAdd, ukSub, ukMul, ukMadd, ukMsub, ukMax, ukMin, ukItof, ukFtoi, ukAbs, ukOpMula, ukOpMsub);
  // The second operand: ft's own field, ft's broadcast field, Q or I.

  TSource = (usVector, usBroadcast, usQ, usI);
var
  R: TPS2Reg128;
begin
  var Dest := (Op shr 21) and $F;
  var Ft := Integer((Op shr 16) and 31);
  var Fs := Integer((Op shr 11) and 31);
  var Fd := Integer((Op shr 6) and 31);
  FUpperReg := -1;
  var Funct := Op and $3F;
  var Target := Fd;
  var Kind := ukInvalid;
  var Source := usBroadcast;
  if Funct >= $3C then
  begin
    // Special: ACC forms and conversions; index = fd field << 2 | bc.
    Funct := ((Op shr 4) and $7C) or (Op and 3);
    Target := 32;
    case Funct of
      $00..$03:
        Kind := ukAdd;
      $04..$07:
        Kind := ukSub;
      $08..$0B:
        Kind := ukMadd;
      $0C..$0F:
        Kind := ukMsub;
      $10..$13:
        begin
          Kind := ukItof;
          Target := Ft;
        end;
      $14..$17:
        begin
          Kind := ukFtoi;
          Target := Ft;
        end;
      $18..$1B:
        Kind := ukMul;
      $1C:
        begin
          Kind := ukMul;
          Source := usQ;
        end;
      $1D:
        begin
          Kind := ukAbs;
          Target := Ft;
        end;
      $1E:
        begin
          Kind := ukMul;
          Source := usI;
        end;
      $1F:
        begin
          // CLIP: |fs.xyz| against |ft.w|.
          var W := Abs(EEFloatIn(FVF[Ft].UW[3]));
          var C: Cardinal := 0;
          for var K := 0 to 2 do
          begin
            var V := EEFloatIn(FVF[Fs].UW[K]);
            if V > W then
              C := C or (Cardinal(1) shl (K * 2));
            if V < -W then
              C := C or (Cardinal(2) shl (K * 2));
          end;
          S.Clip := ((S.Clip shl 6) or C) and $FFFFFF;
          if Micro and (S.ClipQCount < 4) then
          begin
            S.ClipQValue[S.ClipQCount] := S.Clip;
            S.ClipQReady[S.ClipQCount] := S.Cycles + 4;
            Inc(S.ClipQCount);
          end
          else if not Micro then
            S.ClipBase := S.Clip;
          Exit;
        end;
      $20, $22, $24, $26:
        begin
          if Funct >= $24 then
            Kind := ukSub
          else
            Kind := ukAdd;
          if (Funct and 2) = 0 then
            Source := usQ
          else
            Source := usI;
        end;
      $21, $23, $25, $27:
        begin
          if Funct >= $24 then
            Kind := ukMsub
          else
            Kind := ukMadd;
          if (Funct and 2) = 0 then
            Source := usQ
          else
            Source := usI;
        end;
      $28, $29, $2A, $2C, $2D:
        begin
          case Funct of
            $28:
              Kind := ukAdd;
            $29:
              Kind := ukMadd;
            $2A:
              Kind := ukMul;
            $2C:
              Kind := ukSub;
          else
            Kind := ukMsub;
          end;
          Source := usVector;
        end;
      $2E:
        begin
          // OPMULA: ACC.xyz = fs.yzx * ft.zxy
          Kind := ukOpMula;
          Dest := Dest and $E;
        end;
    end;
  end
  else
    case Funct of
      $00..$03:
        Kind := ukAdd;
      $04..$07:
        Kind := ukSub;
      $08..$0B:
        Kind := ukMadd;
      $0C..$0F:
        Kind := ukMsub;
      $10..$13:
        Kind := ukMax;
      $14..$17:
        Kind := ukMin;
      $18..$1B:
        Kind := ukMul;
      $1C:
        begin
          Kind := ukMul;
          Source := usQ;
        end;
      $1D:
        begin
          Kind := ukMax;
          Source := usI;
        end;
      $1E:
        begin
          Kind := ukMul;
          Source := usI;
        end;
      $1F:
        begin
          Kind := ukMin;
          Source := usI;
        end;
      $20, $22, $24, $26:
        begin
          if Funct >= $24 then
            Kind := ukSub
          else
            Kind := ukAdd;
          if (Funct and 2) = 0 then
            Source := usQ
          else
            Source := usI;
        end;
      $21, $23, $25, $27:
        begin
          if Funct >= $24 then
            Kind := ukMsub
          else
            Kind := ukMadd;
          if (Funct and 2) = 0 then
            Source := usQ
          else
            Source := usI;
        end;
      $28..$2D:
        begin
          case Funct of
            $28:
              Kind := ukAdd;
            $29:
              Kind := ukMadd;
            $2A:
              Kind := ukMul;
            $2B:
              Kind := ukMax;
            $2C:
              Kind := ukSub;
          else
            Kind := ukMsub;
          end;
          Source := usVector;
        end;
      $2E:
        begin
          // OPMSUB: fd.xyz = ACC.xyz - fs.yzx * ft.zxy
          Kind := ukOpMsub;
          Dest := Dest and $E;
        end;
      $2F:
        begin
          Kind := ukMin;
          Source := usVector;
        end;
    end;
  // NOP and undefined instruction encodings have no upper result.
  if Kind = ukInvalid then
    Exit;
  // The arithmetic on all four fields at once (the fields not written are
  // dropped, with their flags); the rest field by field.
  var A := PPS2Reg128(@FVF[Fs]);
  var B := PPS2Reg128(@FVF[Ft]);
  var Other: TPS2Reg128;
  case Source of
    usVector:
      Other := B^;
    usBroadcast:
      begin
        var V := B.UW[Op and 3];
        Other.UW[0] := V;
        Other.UW[1] := V;
        Other.UW[2] := V;
        Other.UW[3] := V;
      end;
    usQ:
      begin
        Other.UW[0] := S.Q;
        Other.UW[1] := S.Q;
        Other.UW[2] := S.Q;
        Other.UW[3] := S.Q;
      end;
    usI:
      begin
        Other.UW[0] := S.I;
        Other.UW[1] := S.I;
        Other.UW[2] := S.I;
        Other.UW[3] := S.I;
      end;
  end;
  var F: Cardinal := 0;
  case Kind of
    ukAdd:
      PS2Add4(A^, Other, R, F);
    ukSub:
      begin
        Other.Lo := Other.Lo xor UInt64($8000000080000000);
        Other.Hi := Other.Hi xor UInt64($8000000080000000);
        PS2Add4(A^, Other, R, F);
      end;
    ukMul:
      PS2Mul4(A^, Other, R, F);
    ukMadd, ukMsub, ukOpMula, ukOpMsub:
      begin
        var M: TPS2Reg128;
        if Kind in [ukOpMula, ukOpMsub] then
        begin
          // fs.yzx * ft.zxy.
          var X: TPS2Reg128;
          X.UW[0] := A.UW[1];
          X.UW[1] := A.UW[2];
          X.UW[2] := A.UW[0];
          X.UW[3] := 0;
          Other.UW[0] := B.UW[2];
          Other.UW[1] := B.UW[0];
          Other.UW[2] := B.UW[1];
          Other.UW[3] := 0;
          PS2Mul4(X, Other, M, F);
        end
        else
          PS2Mul4(A^, Other, M, F);
        if Kind = ukOpMula then
          R := M
        else
        begin
          if Kind <> ukMadd then
          begin
            M.Lo := M.Lo xor UInt64($8000000080000000);
            M.Hi := M.Hi xor UInt64($8000000080000000);
          end;
          var F2: Cardinal;
          PS2Add4(S.ACC, M, R, F2);
          F := F or F2;
        end;
      end;
  else
    R := Default(TPS2Reg128);
    for var K := 0 to 3 do
    begin
      if (Dest and FieldBit(K)) = 0 then
        Continue;
      var V := Other.UW[K];
      case Kind of
        ukMax:
          if PS2FloatKey(A.UW[K]) >= PS2FloatKey(V) then
            R.UW[K] := A.UW[K]
          else
            R.UW[K] := V;
        ukMin:
          if PS2FloatKey(A.UW[K]) <= PS2FloatKey(V) then
            R.UW[K] := A.UW[K]
          else
            R.UW[K] := V;
        ukItof:
          begin
            // ITOF0/4/12/15: fixed point to float.
            var Scale: Double := 1;
            case Funct of
              $11:
                Scale := 1 / 16;
              $12:
                Scale := 1 / 4096;
              $13:
                Scale := 1 / 32768;
            end;
            var X: Single := A.SW[K] * Scale;
            R.UW[K] := PCardinal(@X)^;
          end;
        ukFtoi:
          begin
            var Scale: Double := 1;
            case Funct of
              $15:
                Scale := 16;
              $16:
                Scale := 4096;
              $17:
                Scale := 32768;
            end;
            var D := EEFloatIn(A.UW[K]) * Scale;
            if D >= 2147483647.0 then
              R.UW[K] := $7FFFFFFF
            else if D <= -2147483648.0 then
              R.UW[K] := $80000000
            else
              R.SW[K] := Trunc(D);
          end;
        ukAbs:
          R.UW[K] := A.UW[K] and $7FFFFFFF;
      end;
    end;
    FUpperReg := Target;
    FUpperValue := R;
    FUpperMask := Dest;
    Exit;
  end;
  SetFlags(R, Dest, F);
  FUpperReg := Target;
  FUpperValue := R;
  FUpperMask := Dest;
end;

function TPS2VUCore.DataAddress(Base: Cardinal): PPS2Reg128;
begin
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  FTouched[Base and $3FF] := 1;
{$ENDIF}
  Result := PPS2Reg128(FData + ((Base shl 4) and FDataMask));
end;

// EFU arithmetic as ps2autotests' vu/lower/efu shows on hardware: sums and
// squares go through the PS2 multiplier and adder in order; roots and
// reciprocals round to nearest (the EE FPU's DIV.S/SQRT.S steps); a zero
// divisor gives the largest value. A few roots and reciprocals still differ
// from hardware by one unit in the last place.
function EFUSum(A, B: Cardinal): Cardinal; inline;
var
  Flags: Cardinal;
begin
  Result := PS2FloatAdd(A, B, Flags);
end;

function EFUSquares(const V: TPS2Reg128): Cardinal;
var
  Flags: Cardinal;
begin
  Result := EFUSum(EFUSum(PS2FloatMul(V.UW[0], V.UW[0], Flags), PS2FloatMul(V.UW[1], V.UW[1], Flags)),
    PS2FloatMul(V.UW[2], V.UW[2], Flags));
end;

// The square root of |V|; exponent-zero inputs give +0.
function EFURoot(V: Cardinal): Cardinal;
begin
  if (V and $7F800000) = 0 then
    Exit(0);
  Result := PS2FloatNearest(Sqrt(EEFloatIn(V and $7FFFFFFF)));
end;

// 1/V; a zero V gives the largest value, signed like V when Signed.
function EFUReciprocal(V: Cardinal; Signed: Boolean): Cardinal;
begin
  if (V and $7F800000) = 0 then
    if Signed then
      Exit((V and $80000000) or $7FFFFFFF)
    else
      Exit($7FFFFFFF);
  Result := PS2FloatNearest(1 / EEFloatIn(V));
end;

// Squaring a 24-bit significand never loses the multiplier's exceptional
// low bit: when the first mantissa is zero, the identical second operand
// has no negative digit. The 48-bit product gives the truncated square.
function EFUSquareLane(V: Cardinal): Cardinal; inline;
begin
  var E := Integer((V shr 23) and $FF);
  if E < 64 then
    Exit(0);
  if E > 191 then
    Exit($7FFFFFFF);
  var M := (V and $7FFFFF) or $800000;
  var Product := UInt64(M) * M;
  var Carry := Integer(Product shr 47);
  E := 2 * E - 127 + Carry;
  if E > 255 then
    Exit($7FFFFFFF);
  Result := (Cardinal(E) shl 23) or (Cardinal(Product shr (23 + Carry)) and $7FFFFF);
end;

// The inputs are canonical, nonnegative PS2 numbers. Only the smaller
// summand has bits below the larger one's unit; those bits cannot carry
// into the truncated sum, including when its significand overflows.
function EFUAddSquares(A, B: Cardinal): Cardinal; inline;
begin
  if B > A then
  begin
    var T := A;
    A := B;
    B := T;
  end;
  if B = 0 then
    Exit(A);
  var E := A shr 23;
  var Distance := E - (B shr 23);
  if Distance >= 24 then
    Exit(A);
  var M := ((A and $7FFFFF) or $800000) + (((B and $7FFFFF) or $800000) shr Distance);
  if M >= $1000000 then
  begin
    if E = 255 then
      Exit($7FFFFFFF);
    Inc(E);
    M := M shr 1;
  end;
  Result := (E shl 23) or (M and $7FFFFF);
end;

function EFUSquaredLength(const V: TPS2Reg128): Cardinal; inline;
begin
  var XY := EFUAddSquares(EFUSquareLane(V.UW[0]), EFUSquareLane(V.UW[1]));
  Result := EFUAddSquares(XY, EFUSquareLane(V.UW[2]));
end;

function EFULength(V: PPS2Reg128): Cardinal;
begin
  Result := EFURoot(EFUSquaredLength(V^));
end;

function EFUInverseLength(V: PPS2Reg128): Cardinal;
begin
  // Round the root to the guest format before taking its reciprocal.
  Result := EFUReciprocal(EFULength(V), False);
end;

// Lower instruction: integer results land at once; VF results in
// FLowerValue for the commit.
procedure TPS2VUCore.Lower(Op: Cardinal);
begin
  FLowerReg := -1;
  if (Op and $80000000) <> 0 then
  begin
    var Funct := Op and $3F;
    var It := Integer((Op shr 16) and 15);
    var Is_ := Integer((Op shr 11) and 15);
    var Id := Integer((Op shr 6) and 15);
    case Funct of
      $30:
        if Id <> 0 then
          FVI[Id] := Word(Integer(FVI[Is_]) + Integer(FVI[It]));
      $31:
        if Id <> 0 then
          FVI[Id] := Word(Integer(FVI[Is_]) - Integer(FVI[It]));
      $32:
        if It <> 0 then
        begin
          var Imm := Integer((Op shr 6) and 31);
          if (Imm and 16) <> 0 then
            Imm := Imm - 32;
          FVI[It] := Word(Integer(FVI[Is_]) + Imm);
        end;
      $34:
        if Id <> 0 then
          FVI[Id] := FVI[Is_] and FVI[It];
      $35:
        if Id <> 0 then
          FVI[Id] := FVI[Is_] or FVI[It];
      $3C..$3F:
        LowerSpecial(Op);
    end;
    Exit;
  end;
  var Dest := (Op shr 21) and $F;
  var It := Integer((Op shr 16) and 31);
  var Is_ := Integer((Op shr 11) and 31);
  var Imm11 := SignExt11(Op);
  case Op shr 25 of
    $00: // LQ
      begin
        FLowerValue := DataAddress(Cardinal(Integer(FVI[Is_ and 15]) + Imm11))^;
        FLowerReg := It;
        FLowerMask := Dest;
      end;
    $01: // SQ
      begin
        var P := DataAddress(Cardinal(Integer(FVI[It and 15]) + Imm11));
        for var K := 0 to 3 do
          if (Dest and FieldBit(K)) <> 0 then
            P.UW[K] := FVF[Is_].UW[K];
      end;
    $04: // ILW
      begin
        var P := DataAddress(Cardinal(Integer(FVI[Is_ and 15]) + Imm11));
        if (It and 15) <> 0 then
          for var K := 0 to 3 do
            if (Dest and FieldBit(K)) <> 0 then
            begin
              FVI[It and 15] := P.UW[K] and $FFFF;
              Break;
            end;
      end;
    $05: // ISW
      begin
        var P := DataAddress(Cardinal(Integer(FVI[Is_ and 15]) + Imm11));
        for var K := 0 to 3 do
          if (Dest and FieldBit(K)) <> 0 then
            P.UW[K] := FVI[It and 15] and $FFFF;
      end;
    $08, $09: // IADDIU, ISUBIU
      if (It and 15) <> 0 then
      begin
        var Imm := (Op and $7FF) or ((Op shr 10) and $7800);
        if (Op shr 25) = $08 then
          FVI[It and 15] := Word(Integer(FVI[Is_ and 15]) + Integer(Imm))
        else
          FVI[It and 15] := Word(Integer(FVI[Is_ and 15]) - Integer(Imm));
      end;
    $10:
      FVI[1] := Ord((FClipVisible and $FFFFFF) = (Op and $FFFFFF));
    $11:
      begin
        S.Clip := Op and $FFFFFF;
        S.ClipBase := S.Clip;
        S.ClipQCount := 0;
        FClipVisible := S.Clip;
      end;
    $12:
      FVI[1] := Ord((FClipVisible and Op and $FFFFFF) <> 0);
    $13:
      FVI[1] := Ord(((FClipVisible or Op) and $FFFFFF) = $FFFFFF);
    $14:
      if (It and 15) <> 0 then
        FVI[It and 15] := Ord((S.StatusBase and $FFF) = (((Op shr 10) and $800) or (Op and $7FF)));
    $15:
      begin
        var Sticky := (((Op shr 10) and $800) or (Op and $7FF)) and $FC0;
        S.Status := (S.Status and $3F) or Sticky;
        S.StatusBase := (S.StatusBase and $3F) or Sticky;
        for var K := 0 to S.FlagQCount - 1 do
          S.FlagQStatus[K] := (S.FlagQStatus[K] and $3F) or Sticky;
      end;
    $16:
      if (It and 15) <> 0 then
        FVI[It and 15] := S.StatusBase and (((Op shr 10) and $800) or (Op and $7FF));
    $17:
      if (It and 15) <> 0 then
        FVI[It and 15] := (S.StatusBase or (((Op shr 10) and $800) or (Op and $7FF))) and $FFF;
    $18:
      if (It and 15) <> 0 then
        FVI[It and 15] := Ord((S.MACBase and $FFFF) = (FVI[Is_ and 15] and $FFFF));
    $1A:
      if (It and 15) <> 0 then
        FVI[It and 15] := S.MACBase and FVI[Is_ and 15] and $FFFF;
    $1B:
      if (It and 15) <> 0 then
        FVI[It and 15] := (S.MACBase or FVI[Is_ and 15]) and $FFFF;
    $1C:
      if (It and 15) <> 0 then
        FVI[It and 15] := FClipVisible and $FFF;
    $20, $21, $28, $29, $2C, $2D, $2E, $2F:
      begin
        var Take: Boolean;
        var A := SmallInt(Word(FVI[Is_ and 15]));
        var B := SmallInt(Word(FVI[It and 15]));
        if (Is_ and 15) = FBranchReg then
          A := SmallInt(Word(FBranchOld));
        if (It and 15) = FBranchReg then
          B := SmallInt(Word(FBranchOld));
        case Op shr 25 of
          $20, $21:
            Take := True;
          $28:
            Take := Word(A) = Word(B);
          $29:
            Take := Word(A) <> Word(B);
          $2C:
            Take := A < 0;
          $2D:
            Take := A > 0;
          $2E:
            Take := A <= 0;
        else
          Take := A >= 0;
        end;
        if (Op shr 25) = $21 then
        begin
          if (It and 15) <> 0 then
            FVI[It and 15] := ((S.TPC + 16) shr 3) and $FFFF;
        end;
        if Take then
        begin
          S.BranchPending := True;
          S.BranchTarget := Cardinal(Integer(S.TPC) + 8 + Imm11 * 8) and FCodeMask;
        end;
      end;
    $24, $25: // JR, JALR
      begin
        var Target := (FVI[Is_ and 15] * 8) and FCodeMask;
        if ((Op shr 25) = $25) and ((It and 15) <> 0) then
          FVI[It and 15] := ((S.TPC + 16) shr 3) and $FFFF;
        S.BranchPending := True;
        S.BranchTarget := Target;
      end;
  end;
end;

procedure TPS2VUCore.LowerSpecial(Op: Cardinal);
begin
  var Index := ((Op shr 4) and $7C) or (Op and 3);
  var Dest := (Op shr 21) and $F;
  var Ft := Integer((Op shr 16) and 31);
  var Fs := Integer((Op shr 11) and 31);
  var Fsf := Integer((Op shr 21) and 3);
  var Ftf := Integer((Op shr 23) and 3);
  case Index of
    $30: // MOVE
      begin
        FLowerValue := FVF[Fs];
        FLowerReg := Ft;
        FLowerMask := Dest;
      end;
    $31: // MR32
      begin
        var A := FVF[Fs];
        FLowerValue.UW[0] := A.UW[1];
        FLowerValue.UW[1] := A.UW[2];
        FLowerValue.UW[2] := A.UW[3];
        FLowerValue.UW[3] := A.UW[0];
        FLowerReg := Ft;
        FLowerMask := Dest;
      end;
    $34, $36: // LQI, LQD (fs field holds the integer register)
      begin
        var R := Fs and 15;
        if Index = $36 then
        begin
          if R <> 0 then
            FVI[R] := Word(Integer(FVI[R]) - 1);
          FLowerValue := DataAddress(FVI[R])^;
        end
        else
        begin
          FLowerValue := DataAddress(FVI[R])^;
          if R <> 0 then
            FVI[R] := Word(Integer(FVI[R]) + 1);
        end;
        FLowerReg := Ft;
        FLowerMask := Dest;
      end;
    $35, $37: // SQI, SQD: fs is the VF, ft the integer register
      begin
        var R := Ft and 15;
        if (Index = $37) and (R <> 0) then
          FVI[R] := Word(Integer(FVI[R]) - 1);
        var P := DataAddress(FVI[R]);
        for var K := 0 to 3 do
          if (Dest and FieldBit(K)) <> 0 then
            P.UW[K] := FVF[Fs].UW[K];
        if (Index = $35) and (R <> 0) then
          FVI[R] := Word(Integer(FVI[R]) + 1);
      end;
    $38, $39, $3A: // DIV, SQRT, RSQRT -> Q
      begin
        // The divider takes one operation at a time: a new one waits for
        // the previous result.
        if S.QDelay > 0 then
        begin
          S.Q := S.PendingQ;
          S.QDelay := 0;
        end;
        var A := FVF[Fs].UW[Fsf];
        var B := FVF[Ft].UW[Ftf];
        var R: Cardinal;
        S.Status := S.Status and not Cardinal($30);
        case Index of
          $38:
            if (B and $7F800000) = 0 then
            begin
              if (A and $7F800000) = 0 then
                S.Status := S.Status or $410
              else
                S.Status := S.Status or $820;
              R := ((A xor B) and $80000000) or $7FFFFFFF;
            end
            else
            begin
              var D := EEFloatIn(A) / EEFloatIn(B);
              var F: Single := D;
              R := PCardinal(@F)^;
              if (A and $7F800000) = 0 then
                R := (A xor B) and $80000000;
            end;
          $39:
            begin
              if (B and $80000000) <> 0 then
                S.Status := S.Status or $410;
              if (B and $7F800000) = 0 then
                R := 0
              else
              begin
                var F: Single := Sqrt(Abs(EEFloatIn(B)));
                R := PCardinal(@F)^;
              end;
            end;
        else
          begin
            if (B and $7F800000) = 0 then
            begin
              S.Status := S.Status or $820;
              R := (A and $80000000) or $7FFFFFFF;
            end
            else
            begin
              if (B and $80000000) <> 0 then
                S.Status := S.Status or $410;
              var F: Single := EEFloatIn(A) / Sqrt(Abs(EEFloatIn(B)));
              R := PCardinal(@F)^;
              if (A and $7F800000) = 0 then
                R := A and $80000000;
            end;
          end;
        end;
        S.PendingQ := R;
        if Index = $3A then
          S.QDelay := 13
        else
          S.QDelay := 7;
      end;
    $3B: // WAITQ
      if S.QDelay > 0 then
      begin
        S.Q := S.PendingQ;
        S.QDelay := 0;
      end;
    $3C: // MTIR
      if (Ft and 15) <> 0 then
        FVI[Ft and 15] := FVF[Fs].UW[Fsf] and $FFFF;
    $3D: // MFIR
      begin
        var V := Cardinal(Integer(SmallInt(Word(FVI[Fs and 15]))));
        for var K := 0 to 3 do
          FLowerValue.UW[K] := V;
        FLowerReg := Ft;
        FLowerMask := Dest;
      end;
    $3E: // ILWR
      if (Ft and 15) <> 0 then
      begin
        var P := DataAddress(FVI[Fs and 15]);
        for var K := 0 to 3 do
          if (Dest and FieldBit(K)) <> 0 then
          begin
            FVI[Ft and 15] := P.UW[K] and $FFFF;
            Break;
          end;
      end;
    $3F: // ISWR
      begin
        var P := DataAddress(FVI[Fs and 15]);
        for var K := 0 to 3 do
          if (Dest and FieldBit(K)) <> 0 then
            P.UW[K] := FVI[Ft and 15] and $FFFF;
      end;
    $40, $41: // RNEXT, RGET
      begin
        if Index = $40 then
        begin
          // 23-bit generator (x^23 + x^5 + 1 style feedback).
          var X := S.R and $7FFFFF;
          var Bit := ((X shr 4) xor (X shr 22)) and 1;
          S.R := $3F800000 or (((X shl 1) or Bit) and $7FFFFF);
        end;
        for var K := 0 to 3 do
          FLowerValue.UW[K] := S.R;
        FLowerReg := Ft;
        FLowerMask := Dest;
      end;
    $42:
      S.R := $3F800000 or (FVF[Fs].UW[Fsf] and $7FFFFF);
    $43:
      S.R := $3F800000 or ((S.R xor FVF[Fs].UW[Fsf]) and $7FFFFF);
    $64: // MFP
      begin
        for var K := 0 to 3 do
          FLowerValue.UW[K] := S.P;
        FLowerReg := Ft;
        FLowerMask := Dest;
      end;
    $68: // XTOP
      if (Ft and 15) <> 0 then
        FVI[Ft and 15] := FVI[16 + 10];
    $69: // XITOP
      if (Ft and 15) <> 0 then
        FVI[Ft and 15] := FVI[16 + 11];
    $6C: // XGKICK
      if Assigned(FOnKick) then
        StartKick((FVI[Fs and 15] * 16) and FDataMask);
    $70..$7E: // EFU -> P
      begin
        var V := FVF[Fs];
        var F := V.UW[Fsf];
        var R: Cardinal := 0;
        case Index of
          $70:
            R := EFUSquares(V);                                // ESADD
            $71:
            R := EFUReciprocal(EFUSquares(V), False);          // ERSADD
            $72:
            R := EFURoot(EFUSquares(V));                       // ELENG
            $73:
            R := EFUReciprocal(EFURoot(EFUSquares(V)), False); // ERLENG
            $76:
            R := EFUSum(EFUSum(EFUSum(V.UW[0], V.UW[1]), V.UW[2]), V.UW[3]); // ESUM
            $78:
            R := EFURoot(F);                                   // ESQRT
            $79:
            R := EFUReciprocal(EFURoot(F), False);             // ERSQRT
            $7A:
            R := EFUReciprocal(F, True);                       // ERCPR
            $74, $75, $7C..$7E:
            begin
              // EATAN, ESIN and EEXP: host functions, not the EFU's series.
              var X := EEFloatIn(V.UW[0]);
              var D: Double := 0;
              case Index of
                $74:
                  if X <> 0 then
                    D := ArcTan(EEFloatIn(V.UW[1]) / X);
                $75:
                  if X <> 0 then
                    D := ArcTan(EEFloatIn(V.UW[2]) / X);
                $7C:
                  D := Sin(EEFloatIn(F));
                $7D:
                  D := ArcTan(EEFloatIn(F));
                $7E:
                  D := Exp(-EEFloatIn(F));
              end;
              var H: Single := D;
              R := PCardinal(@H)^;
            end;
        end;
        if Index = $7B then
        begin
          if S.PDelay > 0 then
          begin
            S.P := S.PendingP;
            S.PDelay := 0;
          end;
        end
        else
        begin
          S.PendingP := R;
          S.PDelay := 12;
        end;
      end;
  end;
end;

function TPS2VUCore.Macro(Op: Cardinal): Boolean;
begin
  // COP2 macro: upper-style operations and the lower ones VU0 offers.
  Inc(Touched);
  Result := True;
  if FUseJit and MacroNative(Op) then
    Exit;
  var Funct := Op and $3F;
  FUpperReg := -1;
  FLowerReg := -1;
  // Macro-mode Q results are available at once.
  case Funct of
    $30..$35:
      begin
        Lower(Op or $80000000);
        Exit;
      end;
    $38, $39:
      Exit(True);
    $3C..$3F:
      begin
        var Index := ((Op shr 4) and $7C) or (Op and 3);
        if Index >= $30 then
        begin
          LowerSpecial(Op);
          if S.QDelay > 0 then
          begin
            S.Q := S.PendingQ;
            S.QDelay := 0;
          end;
          if FLowerReg >= 0 then
            CommitVF(FLowerReg, FLowerValue, FLowerMask);
          Exit;
        end;
      end;
  end;
  Upper(Op, False);
  if FUpperReg = 32 then
  begin
    for var K := 0 to 3 do
      if (FUpperMask and FieldBit(K)) <> 0 then
        S.ACC.UW[K] := FUpperValue.UW[K];
  end
  else if FUpperReg >= 0 then
    CommitVF(FUpperReg, FUpperValue, FUpperMask);
end;

{ Pipeline timing }

// The VF registers an upper op reads and writes with their fields (x 8,
// y 4, z 2, w 1; register -1: none). Results going to ACC are not tracked:
// there are no hazard checks on ACC.
procedure TPS2VUCore.UpperRegs(Op: Cardinal; out R: TPS2VURegUse);
begin
  var Fs := Integer((Op shr 11) and 31);
  var Ft := Integer((Op shr 16) and 31);
  var Fd := Integer((Op shr 6) and 31);
  var Mask := (Op shr 21) and $F;
  // Broadcast ops read one field of ft.
  var Bc := FieldBit(Integer(Op and 3));
  R.Dest := -1;
  R.DestMask := Mask;
  R.S1 := -1;
  R.S2 := -1;
  R.M1 := Mask;
  R.M2 := Mask;
  var F := Integer(Op and $3F);
  if F >= $3C then
  begin
    var X := (Integer((Op shr 6) and 31) shl 2) or (F and 3);
    case X of
      $00..$0F, $18..$1B:
        begin
          R.S1 := Fs;
          R.S2 := Ft;
          R.M2 := Bc;
        end;
      $28..$2D:
        begin
          R.S1 := Fs;
          R.S2 := Ft;
        end;
      $2E:
        begin
          // OPMULA: the cross product reads x, y and z of both.
          R.S1 := Fs;
          R.S2 := Ft;
          R.M1 := $E;
          R.M2 := $E;
        end;
      $10..$17, $1D:
        begin
          R.S1 := Fs;
          R.Dest := Ft;
        end;
      $1C, $1E, $20..$27:
        R.S1 := Fs;
      $1F:
        begin
          // CLIP: fs.xyz against ft.w.
          R.S1 := Fs;
          R.S2 := Ft;
          R.M1 := $E;
          R.M2 := 1;
        end;
    end;
    Exit;
  end;
  case F of
    $00..$1B:
      begin
        R.S1 := Fs;
        R.S2 := Ft;
        R.M2 := Bc;
        R.Dest := Fd;
      end;
    $28..$2D, $2F:
      begin
        R.S1 := Fs;
        R.S2 := Ft;
        R.Dest := Fd;
      end;
    $2E:
      begin
        // OPMSUB
        R.S1 := Fs;
        R.S2 := Ft;
        R.M1 := $E;
        R.M2 := $E;
        R.Dest := Fd;
      end;
    $1C..$27:
      begin
        R.S1 := Fs;
        R.Dest := Fd;
      end;
  end;
end;

// The VF registers a lower op reads and writes with their fields.
procedure TPS2VUCore.LowerRegs(Op: Cardinal; out R: TPS2VURegUse);
begin
  var Fs := Integer((Op shr 11) and 31);
  var Ft := Integer((Op shr 16) and 31);
  var Mask := (Op shr 21) and $F;
  // Single-field operands (DIV, SQRT, RSQRT, MTIR, EFU): fsf, ftf.
  var Fsf := FieldBit(Integer((Op shr 21) and 3));
  var Ftf := FieldBit(Integer((Op shr 23) and 3));
  R.Dest := -1;
  R.DestMask := Mask;
  R.S1 := -1;
  R.S2 := -1;
  R.M1 := Mask;
  R.M2 := Mask;
  case Op shr 25 of
    $00:
      R.Dest := Ft;
    $01:
      R.S1 := Fs;
    $40:
      if (Op and $3F) >= $3C then
        case (Integer((Op shr 6) and 31) shl 2) or Integer(Op and 3) of
          $30:
            begin
              R.S1 := Fs;
              R.Dest := Ft;
            end;
          $31:
            begin
              // MR32: x from y, y from z, z from w, w from x.
              R.S1 := Fs;
              R.M1 := ((Mask shr 1) and 7) or ((Mask and 1) shl 3);
              R.Dest := Ft;
            end;
          $34, $36, $3D, $64:
            R.Dest := Ft;
          $35, $37:
            R.S1 := Fs;
          $3C:
            begin
              R.S1 := Fs;
              R.M1 := Fsf;
            end;
          $70..$7E:
            begin
              R.S1 := Fs;
              R.M1 := $F;
            end;
          $38, $3A:
            begin
              R.S1 := Fs;
              R.M1 := Fsf;
              R.S2 := Ft;
              R.M2 := Ftf;
            end;
          $39:
            begin
              R.S1 := Ft;
              R.M1 := Ftf;
            end;
        end;
  end;
end;

function TPS2VUCore.ReadyAt(Reg: Integer; Mask: Cardinal): Int64;
begin
  Result := 0;
  if (Reg <= 0) or (FReadyAny[Reg] <= S.Cycles) then
    Exit;
  for var K := 0 to 3 do
    if ((Mask and FieldBit(K)) <> 0) and (FReady[Reg, K] > Result) then
      Result := FReady[Reg, K];
end;

// Cycles the pair waits for its source fields (hazard checks are per
// field; none on ACC, VF00, I, Q, P, R).
procedure TPS2VUCore.DecodePair(var P: TPS2VUPair; LowerOp, UpperOp: Cardinal);
begin
  P.Native := nil;
  P.Heat := 0;
  P.QueueHint := 0;
  // Every hot entry benefits from compiled pipeline bookkeeping, even when
  // an uncommon opcode inside it still calls a helper.
  P.NativeCandidate := True;
  P.Lower := LowerOp;
  P.Upper := UpperOp;
  P.VIWrite := VIWritten(LowerOp, UpperOp);
  UpperRegs(UpperOp, P.U);
  if (UpperOp and $80000000) = 0 then
    LowerRegs(LowerOp, P.L)
  else
  begin
    P.L := Default(TPS2VURegUse);
    P.L.Dest := -1;
    P.L.S1 := -1;
    P.L.S2 := -1;
  end;
  P.SetsFlags := UpperSetsFlags(UpperOp);
  P.Valid := True;
end;

function TPS2VUCore.DecodedPair(PC, LowerOp, UpperOp: Cardinal): PPS2VUPair;
begin
  Result := @FPairs[PC shr 3];
  if not Result.Valid or (Result.Lower <> LowerOp) or (Result.Upper <> UpperOp) then
  begin
    ClearBody(PC shr 3);
    DecodePair(Result^, LowerOp, UpperOp);
  end;
end;

function TPS2VUCore.HazardStall(const P: TPS2VUPair): Integer;
begin
  var Need := Max(ReadyAt(P.U.S1, P.U.M1), ReadyAt(P.U.S2, P.U.M2));
  Need := Max(Need, Max(ReadyAt(P.L.S1, P.L.M1), ReadyAt(P.L.S2, P.L.M2)));
  Result := 0;
  if Need > S.Cycles then
    Result := Integer(Need - S.Cycles);
end;

// The pair's results are ready four cycles after issue.
procedure TPS2VUCore.NoteWrites(const P: TPS2VUPair);
begin
  if (P.U.Dest > 0) and (P.U.DestMask <> 0) then
  begin
    for var K := 0 to 3 do
      if (P.U.DestMask and FieldBit(K)) <> 0 then
        FReady[P.U.Dest, K] := S.Cycles + 4;
    FReadyAny[P.U.Dest] := S.Cycles + 4;
  end;
  if (P.L.Dest > 0) and (P.L.DestMask <> 0) then
  begin
    for var K := 0 to 3 do
      if (P.L.DestMask and FieldBit(K)) <> 0 then
        FReady[P.L.Dest, K] := S.Cycles + 4;
    FReadyAny[P.L.Dest] := S.Cycles + 4;
  end;
end;

// FMAC ops that update the MAC and status flags (not MAX/MINI, ITOF/FTOI,
// ABS, CLIP, NOP).
function TPS2VUCore.UpperSetsFlags(Op: Cardinal): Boolean;
begin
  var F := Integer(Op and $3F);
  if F >= $3C then
  begin
    var X := (Integer((Op shr 6) and 31) shl 2) or (F and 3);
    Result := not (X in [$10..$17, $1D, $1F, $2B, $2F]);
  end
  else
    Result := (F <= $2F) and not (F in [$10..$17, $1D, $1F, $2B, $2F]);
end;

procedure TPS2VUCore.AdvanceCycles(N: Integer);
begin
  // The preceding integer result is visible after an interlocked pair stalls.
  if N > 0 then
    FLoadReg := -1;
  Inc(S.Cycles, N);
  if S.QDelay > 0 then
  begin
    Dec(S.QDelay, N);
    if S.QDelay <= 0 then
    begin
      S.QDelay := 0;
      S.Q := S.PendingQ;
    end;
  end;
  if S.PDelay > 0 then
  begin
    Dec(S.PDelay, N);
    if S.PDelay <= 0 then
    begin
      S.PDelay := 0;
      S.P := S.PendingP;
    end;
  end;
end;

// XGKICK: the GIF starts reading the packet from VU memory a few cycles
// after the XGKICK (KickLatency) and then takes a quadword every two VU
// cycles while the program goes on, so stores the program makes to the
// packet right after the XGKICK still go out with it (programs kick a
// packet and write its GIF tag or its last quadword in the next pairs). A
// second XGKICK waits for the first transfer; the end of the program or of
// the run hands the rest over at once.
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
// Payload still in local RAM can be copied together only while no store
// can touch it. Keep the final quadword, next tag, and packet limit on
// the original observation path, including any callback at that issue.
procedure TPS2VUCore.UpdatePacketFence;
begin
  FPacketFence := Low(Int64);
  if not FPostOnly or (FKickAddress and 15 <> 0) or (FKickCount < 0)
    or (FKickNextTag <= FKickCount) or (FKickStart < 0) or (FKickStart > High(Int64) - 2048) then
    Exit;
  var Stop := Min(1024, FKickNextTag);
  if FKickEnd >= 0 then
    Stop := Min(Stop, FKickEnd);
  if Stop <= FKickCount then
    Exit;
  FPacketBase := FKickAddress shr 4;
  FPacketFence := FKickStart + (Stop - 1) * 2;
end;
{$ENDIF}

procedure TPS2VUCore.StartKick(Address: Cardinal);
begin
  if FKickPending then
    TakeKick(True);
  if Length(FKickBuf) = 0 then
    SetLength(FKickBuf, (FDataMask + 1) div 16);
  FKickPending := True;
  FKickAddress := Address;
  FKickStart := S.Cycles + KickLatency;
  FKickDue := FKickStart;
  FKickCount := 0;
  FKickNextTag := 0;
  FKickEnd := -1;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  FPacketFence := Low(Int64);
{$ENDIF}
  TakeKick(False);
end;

// Two or more disjoint payload quadwords. The short runs between
// stores need no alignment or padding beyond the last due quadword.
procedure CopyKickPayload(Source, Target: PByte; Bytes: Integer);
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
asm
        .       NOFRAME
@@Pair:
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rcx + 16]
        movdqu  [rdx], xmm0
        movdqu  [rdx + 16], xmm1
        sub     r8d, 32
        jz      @@Done
        add     rcx, 32
        add     rdx, 32
        cmp     r8d, 32
        jae     @@Pair
        movdqu  xmm0, [rcx]
        movdqu  [rdx], xmm0
@@Done:
end;
{$ELSE}
begin
  Move(Source^, Target^, Bytes);
end;
{$ENDIF}

procedure TPS2VUCore.TakeKick(All: Boolean);
begin
  var Limit: Integer := Length(FKickBuf);
  var Due := Limit;
  if not All then
  begin
    if S.Cycles < FKickDue then
      Exit;
    if (S.Cycles - FKickDue < 2) and (FKickCount < FKickNextTag) and (FKickCount + 1 < Limit) and
      ((FKickEnd < 0) or (FKickCount + 1 < FKickEnd)) then
    begin
      // A lone payload quadword cannot parse a tag or complete the packet.
      var Src := PUInt64(FData + ((FKickAddress + Cardinal(FKickCount) * 16) and FDataMask));
      FKickBuf[FKickCount].Lo := Src[0];
      FKickBuf[FKickCount].Hi := Src[1];
      Inc(FKickCount);
      Inc(FKickDue, 2);
      Exit;
    end;
    var N := (S.Cycles - FKickStart) div 2 + 1;
    if N < Limit then
      Due := Integer(N);
  end;
  // Bound this observation once. An EOP parsed below can shorten it,
  // but no later store may be sampled until the next progress point.
  if (FKickEnd >= 0) and (FKickEnd < Due) then
    Due := FKickEnd;
  while FKickCount < Due do
  begin
    var At := (FKickAddress + Cardinal(FKickCount) * 16) and FDataMask;
    var Source := FData + At;
    var Target: PByte := @FKickBuf[FKickCount];
    if PS2VUKickRuns and (FKickCount < FKickNextTag) then
    begin
      // Never include a tag or cross the end of local RAM in a run.
      var Last := Min(Due, FKickNextTag);
      var N := Min(Last - FKickCount, Integer((FDataMask + 1 - At) div 16));
      if N > 1 then
      begin
        var Bytes := N * 16;
        if (Source + Bytes <= Target) or (Target + Bytes <= Source) then
        begin
          CopyKickPayload(Source, Target, Bytes);
          Inc(FKickCount, N);
          Continue;
        end;
      end;
    end;
    // An aliased source may see the low write before the high read.
    var Lo := PUInt64(Source)^;
    PUInt64(Target)^ := Lo;
    PUInt64(Target + 8)^ := PUInt64(Source + 8)^;
    if FKickCount = FKickNextTag then
    begin
      var NLoop := Integer(Lo and $7FFF);
      var Flg := Cardinal(Lo shr 58) and 3;
      var NReg := Integer(Lo shr 60);
      if NReg = 0 then
        NReg := 16;
      var Size: Integer;
      case Flg of
        0:
          Size := NLoop * NReg;
        1:
          Size := (NLoop * NReg + 1) div 2;
      else
        Size := NLoop;
      end;
      FKickNextTag := FKickCount + 1 + Size;
      if (Lo and $8000) <> 0 then
      begin
        FKickEnd := FKickNextTag;
        if FKickEnd < Due then
          Due := FKickEnd;
      end;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      UpdatePacketFence;
{$ENDIF}
    end;
    Inc(FKickCount);
  end;
  if ((FKickEnd >= 0) and (FKickCount >= FKickEnd)) or (FKickCount >= Limit) then
    CompleteKick;
  FKickDue := FKickStart + Int64(2) * FKickCount;
end;

procedure TPS2VUCore.CompleteKick;
begin
  FKickPending := False;
  if Assigned(FOnKick) then
  begin
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
    if (FReuse <> nil) and (TVUReuse(FReuse).FRecording <> nil) then
    begin
      var First := Integer((FKickAddress shr 4) and $3FF);
      var Count := Min(FKickCount, Length(FTouched) - First);
      FillChar(FTouched[First], Count, 1);
      if FKickCount > Count then
        FillChar(FTouched[0], FKickCount - Count, 1);
      TVUReuse(FReuse).Packet(FKickAddress, @FKickBuf[0], FKickCount);
    end;
{$ENDIF}
    FOnKick(FKickAddress, @FKickBuf[0]);
    RefreshFastGate;
  end;
end;

procedure TPS2VUCore.Start(Address: Cardinal);
begin
  Inc(Touched);
  FLoadReg := -1;
  S.TPC := Address and FCodeMask;
  S.Running := True;
  S.BranchPending := False;
  S.EndPending := False;
  S.ClipBase := S.Clip;
  S.ClipQCount := 0;
  S.MACBase := S.MAC;
  S.StatusBase := S.Status;
  S.FlagQCount := 0;
  FillChar(FReady, SizeOf(FReady), 0);
  FillChar(FReadyAny, SizeOf(FReadyAny), 0);
  FBlockMap.RestoredDeadline := 0;
end;

procedure TPS2VUCore.PreparePair(var Run: TPS2VURun);
begin
  var PC := Run.PC;
  var Pair := Run.Pair;
  var LowerOp := Pair.Lower;
  var UpperOp := Pair.Upper;
    // Registers still in the FMAC pipeline stall the pair; Q/P and the
    // clip flag move on meanwhile.
  var Stall := HazardStall(Pair^);
  // Preparation below accounts for one cycle of the remaining delay.
  if (S.QDelay > 1) and (DividerLatency(LowerOp, UpperOp) <> 0) then
    Stall := Max(Stall, S.QDelay - 1);
  if Stall > 0 then
    AdvanceCycles(Stall);
  if FKickPending and (S.Cycles >= FKickDue) then
    TakeKick(False);
  while (S.ClipQCount > 0) and (S.ClipQReady[0] <= S.Cycles) do
  begin
    S.ClipBase := S.ClipQValue[0];
    for var K := 1 to S.ClipQCount - 1 do
    begin
      S.ClipQValue[K - 1] := S.ClipQValue[K];
      S.ClipQReady[K - 1] := S.ClipQReady[K];
    end;
    Dec(S.ClipQCount);
  end;
  FClipVisible := S.ClipBase;
  while (S.FlagQCount > 0) and (S.FlagQReady[0] <= S.Cycles) do
  begin
    S.MACBase := S.FlagQMAC[0];
    S.StatusBase := S.FlagQStatus[0];
    for var K := 1 to S.FlagQCount - 1 do
    begin
      S.FlagQMAC[K - 1] := S.FlagQMAC[K];
      S.FlagQStatus[K - 1] := S.FlagQStatus[K];
      S.FlagQReady[K - 1] := S.FlagQReady[K];
    end;
    Dec(S.FlagQCount);
  end;
  Run.Branching := S.BranchPending;
  Run.Target := S.BranchTarget;
  Run.Ending := S.EndPending;
  S.BranchPending := False;
    // Q and P land after their latency.
  if S.QDelay > 0 then
  begin
    Dec(S.QDelay);
    if S.QDelay = 0 then
      S.Q := S.PendingQ;
  end;
  if S.PDelay > 0 then
  begin
    Dec(S.PDelay);
    if S.PDelay = 0 then
      S.P := S.PendingP;
  end;
    // WAITQ/WAITP stall the whole pair: its upper op sees the new Q/P.
  if (UpperOp and $80000000) = 0 then
    if ((LowerOp and $FE0007FF) = $800003BF) and (S.QDelay > 0) then
    begin
      S.Q := S.PendingQ;
      S.QDelay := 0;
    end
    else if ((LowerOp and $FE0007FF) = $800007BF) and (S.PDelay > 0) then
    begin
      S.P := S.PendingP;
      S.PDelay := 0;
    end;
  if (RunTrace <> nil) and ((RunTraceCount + 1) * 16 <= Length(RunTrace)) then
  begin
    RunTrace[RunTraceCount * 16] := Word(PC);
    for var K := 1 to 15 do
      RunTrace[RunTraceCount * 16 + K] := Word(FVI[K]);
    Inc(RunTraceCount);
  end;
    // An integer register written by the integer unit (ILW, ILWR, MTIR,
    // the integer ALU, LQI/LQD/SQI/SQD address updates) reaches a
    // conditional branch in the next pair only after it has read its
    // operands. Flag reads (FS*/FM*/FC*) reach it at once.
  FBranchReg := FLoadReg;
  FBranchOld := FLoadOld;
  FLoadReg := Pair.VIWrite;
  if FLoadReg >= 0 then
    FLoadOld := FVI[FLoadReg];
  FUpperReg := -1;
  FLowerReg := -1;
end;

procedure TPS2VUCore.FinishPair(var Run: TPS2VURun);
begin
  var PC := Run.PC;
  var Pair := Run.Pair;
  var UpperOp := Pair.Upper;
    // Lower writes first; the upper result wins on the same register.
  if FLowerReg >= 0 then
    CommitVF(FLowerReg, FLowerValue, FLowerMask);
  if FUpperReg = 32 then
  begin
    for var K := 0 to 3 do
      if (FUpperMask and FieldBit(K)) <> 0 then
        S.ACC.UW[K] := FUpperValue.UW[K];
  end
  else if FUpperReg >= 0 then
    CommitVF(FUpperReg, FUpperValue, FUpperMask);
  NoteWrites(Pair^);
  if Pair.SetsFlags and (S.FlagQCount < 4) then
  begin
    S.FlagQMAC[S.FlagQCount] := S.MAC;
    S.FlagQStatus[S.FlagQCount] := S.Status;
    S.FlagQReady[S.FlagQCount] := S.Cycles + 4;
    Inc(S.FlagQCount);
  end;
  Inc(Executed);
  Inc(S.Cycles);
  Inc(Run.Count);
  if Run.Count > Run.Limit - Length(LoopTrace) then
    LoopTrace[Run.Count - (Run.Limit - Length(LoopTrace)) - 1] := PC;
  S.TPC := (PC + 8) and FCodeMask;
  if Run.Branching then
    S.TPC := Run.Target;
  if Run.Ending then
  begin
    S.Running := False;
    S.EndPending := False;
    Exit;
  end;
  if (UpperOp and $40000000) <> 0 then
    S.EndPending := True;
end;

// Pairs from the TPC on, at most Max, after none of which but the last the
// TPC can be StopTPC or the program end: no branch or end takes effect
// before the last, and the TPC goes on straight past StopTPC's place. Run
// of them at once ends where running them one at a time, checking the TPC
// after each, would first find it at StopTPC (or the program ended).
function TPS2VUCore.StraightPairs(StopTPC: Cardinal; Max: Integer): Integer;
begin
  Result := 1;
  if S.BranchPending or S.EndPending or FKickPending then
    Exit;
  var PC := S.TPC and FCodeMask;
  StopTPC := StopTPC and FCodeMask;
  while Result < Max do
  begin
    var Lower := PCardinal(FCode + PC)^;
    var Upper := PCardinal(FCode + PC + 4)^;
    var Next := (PC + 8) and FCodeMask;
    if ((Upper and $40000000) <> 0) or (Next = StopTPC) then
      Exit;
    // A branch: its delay slot as well, after which the TPC may be anywhere.
    if ((Upper and $80000000) = 0) and ((Lower shr 25) >= $20) and ((Lower shr 25) <= $2F) then
      Exit(Min(Result + 1, Max));
    PC := Next;
    Inc(Result);
  end;
end;

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
// The host rounding (MXCSR RC), without the run-time library's call.
function HostRounding: TRoundingMode;
asm
        .       NOFRAME
        stmxcsr [rsp + 8]
        mov     eax, [rsp + 8]
        SHR     eax, 13
        AND     eax, 3
end;
{$ELSE}

function HostRounding: TRoundingMode;
begin
  Result := GetRoundMode;
end;
{$ENDIF}

procedure TPS2VUCore.CheckMath;
begin
  var Mode := HostRounding;
  if (Mode <> FMathMode) or (FMath[vrmAdd] = nil) then
  begin
    FMathMode := Mode;
    FMath[vrmAdd] := PS2RegisterMathNativeFor(vrmAdd, Mode);
    FMath[vrmMul] := PS2RegisterMathNativeFor(vrmMul, Mode);
    FAccMath[False] := PS2RegisterAccNative(False, Mode);
    FAccMath[True] := PS2RegisterAccNative(True, Mode);
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    if FIndex = 0 then
      FPollMadd := PS2PollMaddNative(Mode);
{$ENDIF}
    FAccMathCached[False] := PS2RegisterAccCachedNative(False, Mode);
    FAccMathCached[True] := PS2RegisterAccCachedNative(True, Mode);
  end;
end;

procedure TPS2VUCore.HoldMath(Held: Boolean);
begin
  if Held then
  begin
    // (While the EE runs, FMath is for its rounding already: TPS2VU0.)
    if (FMathHeld = 0) and not FMacroMathKnown then
      CheckMath;
    Inc(FMathHeld);
  end
  else
    Dec(FMathHeld);
end;

// One pair interpreted (apart from Run: its frame stays small for the
// generated code's short runs).
procedure TPS2VUCore.InterpretPair(var Context: TPS2VURun; PC: Cardinal; Pair: PPS2VUPair);
begin
  var LowerOp := Pair.Lower;
  var UpperOp := Pair.Upper;
  Context.PC := PC;
  Context.Pair := Pair;
  PreparePair(Context);
  Upper(UpperOp, True);
  if (UpperOp and $80000000) <> 0 then
    S.I := LowerOp
  else
    Lower(LowerOp);
  FinishPair(Context);
end;

function TPS2VUCore.Run(MaxPairs: Integer): Boolean;
begin
  Result := RunPairs(MaxPairs, False);
end;

function TPS2VUCore.RunPairs(MaxPairs: Integer; DrainPoll: Boolean): Boolean;
begin
  // (The host rounding stays as it is for the whole run: the routines for
  // it, before generated code first runs.)
  Inc(Touched);
  var MathChecked := FMathHeld > 0;
  var Context := Default(TPS2VURun);
  Context.Limit := MaxPairs;
  Context.LoopCut := MaxPairs;
  Context.DrainPoll := DrainPoll and (S.Cycles >= 0) and (S.Cycles < High(Int64) - 4096);
  RefreshFastGate;
  while S.Running and (Context.Count < Context.Limit) do
  begin
    var PC := S.TPC and FCodeMask;
    var LowerOp := PCardinal(FCode + PC)^;
    var UpperOp := PCardinal(FCode + PC + 4)^;
    var Pair := DecodedPair(PC, LowerOp, UpperOp);
    if FUseJit and Pair.NativeCandidate and (JitSupported or (FJit <> nil)) then
    begin
      if Pair.Native = nil then
      begin
        Inc(Pair.Heat);
        if Pair.Heat >= PS2VUCompileHeat then
          Pair.Native := CompileBlock(PC)
        else if Pair.Entry then
          // (Decoded again where a block was compiled: a program uploaded
          // again finds the block kept for its words at once.)
          Pair.Native := CachedBlock(PC);
      end;
    end;
    if FUseJit and (Pair.Native <> nil) then
    begin
      if not MathChecked then
      begin
        MathChecked := True;
        CheckMath;
      end;
      var Before := Context.Count;
      Context.Invalid := False;
      FJit.InvokeKeeping(Pair.Native, NativeUInt(Self), NativeUInt(@Context));
      Inc(FJitBlocks);
      Inc(FJitRuns, Context.Count - Before);
      if Context.Invalid then
      begin
        Pair.Native := nil;
        ClearBody(PC shr 3);
        // A chained successor can have detected the stale pair.
        ClearBody((S.TPC and FCodeMask) shr 3);
        FPairs[(S.TPC and FCodeMask) shr 3].Native := nil;
      end;
      if Context.Count <> Before then
        Continue;
    end;
    Context.CarryKnown := 0;
    InterpretPair(Context, PC, Pair);
  end;
  if FKickPending then
    TakeKick(True);
{$IFDEF PS2_CHECKED}
  if MathChecked and (GetRoundMode <> FMathMode) then
    raise Exception.Create('VU run changed the host rounding');
{$ENDIF}
  Result := not S.Running;
end;

procedure TPS2VUCore.RunVIFProgram(Now: Int64);
begin
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  if FUseJit and PS2VectorAVX2 and (FIndex = 1) and FVectorMemorySafe
    and (FCodeMask = $3FFF) and (FDataMask = $3FFF)
    and (RunTrace = nil) and not Assigned(OnRunProgram)
    and FPacketSink and not FKickPending and Assigned(FOnKick)
    and not FLoopMemoModel and ((ReadHostMXCSR and $1F80) = $1F80)
    and (S.Cycles >= 0) and (S.Cycles < High(Int64) - 32000000) then
  begin
    if FReuse = nil then
      FReuse := TVUReuse.Create;
    var Before := S.Cycles;
    FPostOnly := True;
    try
      TVUReuse(FReuse).Execute(Self, 4000000);
    finally
      FPostOnly := False;
    end;
    S.BusyUntil := Now + (S.Cycles - Before);
    Exit;
  end;
{$ENDIF}
  RunProgram(Now, 4000000);
end;

procedure TPS2VUCore.RunProgram(Now: Int64; MaxPairs: Integer);
begin
  if Assigned(OnRunProgram) then
    OnRunProgram();
  var Before := S.Cycles;
  Run(MaxPairs);
  S.BusyUntil := Now + (S.Cycles - Before);
end;

function TPS2VUCore.VectorOffsets: string;
begin
  Result :=
    Format(
    'acc=%d upper=%d lower=%d operand=%d product=%d lanes=%d size=%d',
    [
      NativeUInt(@S.ACC) - NativeUInt(Self),
      NativeUInt(@FUpperValue) - NativeUInt(Self),
      NativeUInt(@FLowerValue) - NativeUInt(Self),
      NativeUInt(@FJitOperand) - NativeUInt(Self),
      NativeUInt(@FJitProduct) - NativeUInt(Self),
      NativeUInt(@FLanesXYZ) - NativeUInt(Self),
      InstanceSize
    ]
  );
end;

function TPS2VUCore.Busy(Now: Int64): Boolean;
begin
  Result := S.Running or (Now < S.BusyUntil);
end;

procedure TPS2VUCore.SerializeState(State: TStateArchive);
begin
  // (Code memory may come with the snapshot.)
  NoteCodeWritten;
  Inc(Touched);
  State.Field(S, SizeOf(S));
  if State.Loading then
  begin
    FLoadReg := -1;
    // (Results in the FMAC pipeline are not saved: none is pending. Every
    // ready time is then within three cycles of the cycle count, as after
    // any pair, which scheduled runs rely on.)
    FillChar(FReady, SizeOf(FReady), 0);
    FillChar(FReadyAny, SizeOf(FReadyAny), 0);
    FBlockMap.RestoredDeadline := 0;
  end;
end;

procedure TPS2VUCore.SaveRun(out C: TPS2VUCoreSaved);
begin
  C.S := S;
  C.LoadReg := FLoadReg;
  C.BranchReg := FBranchReg;
  C.LoadOld := FLoadOld;
  C.BranchOld := FBranchOld;
  C.ClipVisible := FClipVisible;
  C.JitClip := FJitClip;
  C.JitClipSet := FJitClipSet;
  C.JitLazyMAC := FJitLazyMAC;
  C.KickPending := FKickPending;
  C.KickAddress := FKickAddress;
  C.KickStart := FKickStart;
  C.KickCount := FKickCount;
  C.KickNextTag := FKickNextTag;
  C.KickEnd := FKickEnd;
  // (All of it: PATH1 in a tag an earlier packet left open takes quadwords
  // past those a kick copied, as the buffer has them.)
  C.KickBuf := Copy(FKickBuf);
  Move(FReady, C.Ready, SizeOf(FReady));
  Move(FReadyAny, C.ReadyAny, SizeOf(FReadyAny));
  C.Executed := Executed;
  C.JitRuns := FJitRuns;
end;

procedure TPS2VUCore.RestoreRun(const C: TPS2VUCoreSaved);
begin
  NoteCodeWritten;
  Inc(Touched);
  S := C.S;
  FLoadReg := C.LoadReg;
  FBranchReg := C.BranchReg;
  FLoadOld := C.LoadOld;
  FBranchOld := C.BranchOld;
  FClipVisible := C.ClipVisible;
  FJitClip := C.JitClip;
  FJitClipSet := C.JitClipSet;
  FJitLazyMAC := C.JitLazyMAC;
  FKickPending := C.KickPending;
  FKickAddress := C.KickAddress;
  FKickStart := C.KickStart;
  FKickCount := C.KickCount;
  FKickDue := FKickStart + Int64(2) * FKickCount;
  FKickNextTag := C.KickNextTag;
  FKickEnd := C.KickEnd;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  UpdatePacketFence;
{$ENDIF}
  if Length(C.KickBuf) > 0 then
  begin
    if Length(FKickBuf) = 0 then
      SetLength(FKickBuf, (FDataMask + 1) div 16);
    Move(C.KickBuf[0], FKickBuf[0], Length(C.KickBuf) * SizeOf(TPS2Reg128));
  end;
  Move(C.Ready, FReady, SizeOf(FReady));
  Move(C.ReadyAny, FReadyAny, SizeOf(FReadyAny));
  FBlockMap.RestoredDeadline := 0;
  var Horizon := High(Int64);
  if S.Cycles < High(Int64) - 3 then
    Horizon := S.Cycles + 3;
  for var R := 1 to 31 do
    for var K := 0 to 3 do
      if (FReady[R, K] > Horizon) and (FReady[R, K] > FBlockMap.RestoredDeadline) then
        FBlockMap.RestoredDeadline := FReady[R, K];
  RefreshFastGate;
  Executed := C.Executed;
  FJitRuns := C.JitRuns;
end;

{ TPS2VU0 }

constructor TPS2VU0.Create(Code, Data: PByte);
begin
  FCore := TPS2VUCore.Create(0, @VF, @VI, Code, Data, $1000, $1000);
  inherited Create;
end;

destructor TPS2VU0.Destroy;
begin
  FCore.Free;
  inherited;
end;

procedure TPS2VU0.Reset;
begin
  Inc(FTouches);
  inherited Reset;
  if FCore <> nil then
    FCore.Reset;
  FBlocked := False;
  FSpinValid := False;
end;

function TPS2VU0.ReadControl(Index: Integer): Cardinal;
begin
  case Index of
    0..15:
      Result := VI[Index] and $FFFF;
    16:
      Result := FCore.S.Status;
    17:
      Result := FCore.S.MAC;
    18:
      Result := FCore.S.Clip;
    20:
      Result := FCore.S.R;
    21:
      Result := FCore.S.I;
    22:
      Result := FCore.S.Q;
    23:
      Result := FCore.S.P;
    26:
      Result := FCore.S.TPC shr 3;
    29:
      begin
      // VPU-STAT: VBS0 (VU0 busy) bit 0, VBS1 bit 8.
        Result := Ord(FCore.Busy(Now));
        if (FVU1 <> nil) and VU1Busy then
          Result := Result or $100;
      end;
  else
    Result := VI[Index and 31];
  end;
end;

procedure TPS2VU0.WriteControl(Index: Integer; Value: Cardinal);
begin
  // (VI too: compared whole by the probes.)
  if not (Index in [1..15]) then
    Inc(FTouches);
  case Index of
    0:
      ;
    1..15:
      VI[Index] := Value and $FFFF;
    16:
      FCore.S.Status := (FCore.S.Status and $3F) or (Value and $FC0);
    // MAC flags and the reserved registers ignore writes (ps2autotests
    // cpu/vu0_macro/transfer on hardware).
      17, 19, 23..25:
      ;
    18:
      FCore.S.Clip := Value and $FFFFFF;
    20:
      FCore.S.R := Value and $7FFFFF;
    21:
      FCore.S.I := Value;
    22:
      FCore.S.Q := Value;
    27:
      VI[27] := Value and $FFFF;
    28:
      begin
      // FBRST: reset VU0 (bit 1) / VU1 (bit 9).
        if (Value and 2) <> 0 then
          FCore.Reset;
        if ((Value and $200) <> 0) and (FVU1 <> nil) then
          ResetVU1;
      end;
    31:
      begin
      // CMSAR1 keeps the 16-bit address it starts VU1 at.
        VI[31] := Value and $FFFF;
        if Assigned(FCMSAR1Start) then
          FCMSAR1Start(Value);
      end;
  else
    VI[Index and 31] := Value;
  end;
end;

function TPS2VU0.Execute(Op: Cardinal): Boolean;
begin
  Inc(FTouches);
  case Op and $3F of
    $38, $39:
      begin
        // VCALLMS imm15 / VCALLMSR (CMSAR0): run the micro program now.
        var Address: Cardinal;
        if (Op and $3F) = $38 then
          Address := ((Op shr 6) and $7FFF) * 8
        else
          Address := (VI[27] and $FFFF) * 8;
        // A program still running is waited for first.
        Interlock;
        FBlocked := False;
        FCore.Start(Address);
        var Before := FCore.S.Cycles;
        RunUntilBlocked;
        FCore.S.BusyUntil := Now + (FCore.S.Cycles - Before);
        Exit(True);
      end;
  end;
  // Macro instructions wait for a running micro program.
  Interlock;
  Result := FCore.Macro(Op);
end;

// Whether Count 64-bit words at A and B are equal (CompareMem without the
// call, for the register files the spin checks compare).
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
// (A multiple of four: 32 bytes a turn, SSE2.)
function SameWords4(A, B: PUInt64; Count: Integer): Boolean;
asm
        .       NOFRAME
        SHR     r8d, 2

@@Loop:
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rcx + 16]
        movdqu  xmm2, [rdx]
        movdqu  xmm3, [rdx + 16]
        pcmpeqb xmm0, xmm2
        pcmpeqb xmm1, xmm3
        pand    xmm0, xmm1
        pmovmskb eax, xmm0
        cmp     eax, $FFFF
        jne     @@Diff
        add     rcx, 32
        add     rdx, 32
        sub     r8d, 1
        jnz     @@Loop
        mov     eax, 1
        ret

@@Diff:
        XOR     eax, eax
end;
{$ENDIF}

function SameWords(A, B: PUInt64; Count: Integer): Boolean;
begin
  {$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  if (Count > 0) and ((Count and 3) = 0) then
    Exit(SameWords4(A, B, Count));
  {$ENDIF}
  var K := 0;
  while K + 4 <= Count do
  begin
    if ((A[K] xor B[K]) or (A[K + 1] xor B[K + 1]) or (A[K + 2] xor B[K + 2]) or (A[K + 3] xor B[K + 3])) <> 0 then
      Exit(False);
    Inc(K, 4);
  end;
  while K < Count do
  begin
    if A[K] <> B[K] then
      Exit(False);
    Inc(K);
  end;
  Result := True;
end;

// A micro program runs alongside the EE. Programs wait in loops on
// registers the EE writes (a VI flag released by CTC2, VF data handed over
// by QMTC2) and hand results back the same way, so the program runs as far
// as it can whenever the EE starts it or looks at VU0: to its end, or until
// it spins without changing anything (Spins). Once it spins, it is only
// probed again (one turn of the loop, which also sees VU memory the EE
// wrote) until the EE changes its registers. A loop that touches no memory
// and came back to the very same state (SpinKnown) is not run for that:
// its turns only take their cycles (SkipSpin), and VF data handed over
// cannot release one that reads no VF register either.
procedure TPS2VU0.RunUntilBlocked;
begin
  if KnownProbe then
    Exit;
  FCore.HoldMath(True);
  try
    RunUntilBlockedHeld;
  finally
    FCore.HoldMath(False);
  end;
end;

// A wait on a VI, an optional leading guard and a straight body ending
// at another wait. The branch before that wait tests the same VI as
// the wait, a register untouched by the entire body.
function MakePollPath(var Path: TVUPollPath; Code: PByte; Limit, PC: Cardinal): Boolean;
const
  EmptyPair = UInt64($000002FF8000033C);
  BranchBack = UInt64($000002FF400007FD);
begin
  Result := False;
  Path.Pairs := 0;
  if PC > Limit + 1 - SizeOf(Path.Code) then
    Exit;
  var Written: Cardinal := 0;
  var Guard := -1;
  // Leave the delay slot and all four pairs of the wait in the key.
  for var I := 0 to High(Path.Code) - 5 do
  begin
    var P := Code + PC + I * 8;
    var Lo := PCardinal(P)^;
    if (PCardinal(P + 4)^ and $F8000000) <> 0 then
      Exit;
    if (Lo and $FFF0F800) = $50000000 then
    begin
      var R := Integer((Lo shr 16) and 15);
      if I = 0 then
        Guard := R
      else
      begin
        if (I < 16) or ((Written and (Cardinal(1) shl R)) <> 0)
          or ((PCardinal(P + 8)^ and $FE0007FF) <> $8000033C) or (PCardinal(P + 12)^ and $F8000000 <> 0)
          or ((PCardinal(P + 16)^ and $FFFFF800) <> (Lo and $FFFFF800)) or (PCardinal(P + 20)^ <> $2FF)
          or (PUInt64(P + 24)^ <> EmptyPair) or (PUInt64(P + 32)^ <> BranchBack) or (PUInt64(P + 40)^ <> EmptyPair) then
          Exit;
        Path.Guard := Guard;
        Path.Wait := R;
        Path.PC := PC;
        Path.Pairs := I + 2;
        Move((Code + PC)^, Path.Code, (Path.Pairs + 4) * 8);
        Exit(True);
      end;
    end
    // LQ/SQ, IADDIU/ISUBIU, MTIR, MOVE and RSQRT. No other branch,
    // kick or observation can intervene before the terminal test.
    else if (Lo shr 25) in [$00, $01] then
      Continue
    else if ((Lo shr 25) in [$08, $09]) or ((Lo and $FE0007FF) = $800003FC) then
      Written := Written or (Cardinal(1) shl ((Lo shr 16) and 15))
    else if ((Lo and $FE0007FF) <> $8000033C) and ((Lo and $FE0007FF) <> $800003BE) then
      Exit;
  end;
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
// Poll bodies include the four waiting pairs. Check at least 22 pairs,
// overlapping the last vector to stay inside the compared program.
function SamePoll(A, B: PByte; Bytes: NativeInt): Boolean;
asm
        .       NOFRAME
        vmovdqu64 zmm0, [rcx]
        vmovdqu64 zmm1, [rcx + 64]
        vmovdqu64 zmm2, [rcx + r8 - 64]
        vpcmpuq k1, zmm0, [rdx], 4
        vpcmpuq k2, zmm1, [rdx + 64], 4
        vpcmpuq k3, zmm2, [rdx + r8 - 64], 4
        korw    k1, k1, k2
        cmp     r8, 192
        jbe     @@Done
        vmovdqu64 zmm0, [rcx + 128]
        vpcmpuq k2, zmm0, [rdx + 128], 4
        korw    k1, k1, k2
        cmp     r8, 256
        jbe     @@Done
        vmovdqu64 zmm0, [rcx + 192]
        vpcmpuq k2, zmm0, [rdx + 192], 4
        korw    k1, k1, k2
@@Done:
        kortestw k1, k3
        sete    al
        vzeroupper
end;

procedure SaveBlockedVF(Src, Dest: Pointer);
asm
        .       NOFRAME
        vmovdqu64 zmm0, [rcx]
        vmovdqu64 [rdx], zmm0
        vmovdqu64 zmm1, [rcx + 64]
        vmovdqu64 [rdx + 64], zmm1
        vmovdqu64 zmm2, [rcx + 128]
        vmovdqu64 [rdx + 128], zmm2
        vmovdqu64 zmm3, [rcx + 192]
        vmovdqu64 [rdx + 192], zmm3
        vmovdqu64 zmm0, [rcx + 256]
        vmovdqu64 [rdx + 256], zmm0
        vmovdqu64 zmm1, [rcx + 320]
        vmovdqu64 [rdx + 320], zmm1
        vmovdqu64 zmm2, [rcx + 384]
        vmovdqu64 [rdx + 384], zmm2
        vmovdqu64 zmm3, [rcx + 448]
        vmovdqu64 [rdx + 448], zmm3
        vzeroupper
end;

function SameVIWide(A, B: Pointer): Boolean;
asm
        .       NOFRAME
        vmovdqu64 zmm0, [rcx]
        vpcmpuq k1, zmm0, [rdx], 4
        kortestw k1, k1
        sete    al
        vzeroupper
end;

procedure TraceTurns(PC, Dest: Pointer);
asm
        .       NOFRAME
        vbroadcasti32x4 zmm0, [rcx]
        vmovdqu64 [rdx], zmm0
        vmovdqu64 [rdx + 64], zmm0
        vzeroupper
end;

function ReadyForPoll(Ready: PInt64; Cycle: Int64): Boolean;
asm
        .       NOFRAME
        vpbroadcastq zmm0, rdx
        vpcmpq  k1, zmm0, [rcx], 1
        vpcmpq  k2, zmm0, [rcx + 64], 1
        vpcmpq  k3, zmm0, [rcx + 128], 1
        vpcmpq  k4, zmm0, [rcx + 192], 1
        korw    k1, k1, k2
        korw    k3, k3, k4
        kortestw k1, k3
        sete    al
        vzeroupper
end;
{$ENDIF}

function TPS2VU0.LeavePoll(out Lead: Integer): Integer;
const
  EmptyPair = UInt64($000002FF8000033C);
  BranchBack = UInt64($000002FF400007FD);
begin
  Result := 0;
  var C := FCore;
  if not SpinSkips or not FProbeKnown or not FSpinValid or (FSpinPairs <> 4) or not FSpinVFFree
    or (FProbeTouched <> C.Touched) or (FProbeTouches <> FTouches) or not C.FVectorMemorySafe
    or (C.RunTrace <> nil) or Assigned(C.JitProfile) or C.FKickPending or (C.FLoadReg <> -1)
    or C.S.EndPending or (C.FJitClipCount <> 0) or (C.S.PDelay <> 0) or (C.S.QDelay <> 0) or not C.FUseJit then
    Exit;
  var Head := C.S.BranchTarget;
  if (Head > C.FCodeMask - 31) or (C.S.TPC < Head) or (C.S.TPC > Head + 24)
    or (((C.S.TPC or Head) and 7) <> 0) or (C.S.BranchPending <> (C.S.TPC = Head + 24)) then
    Exit;
  var P := C.FCode + Head;
  var Cond := PCardinal(P)^;
  if ((Cond and $FFF0F800) <> $50000000) or (PCardinal(P + 4)^ <> $2FF)
    or (Word(VI[(Cond shr 16) and 15]) <> Word(VI[0])) or (PUInt64(P + 8)^ <> EmptyPair)
    or (PUInt64(P + 16)^ <> BranchBack) or (PUInt64(P + 24)^ <> EmptyPair) then
    Exit;
  var PC := Cardinal(Integer(Head) + 8 + 8 * SignExt11(Cond)) and C.FCodeMask;
  var Path: ^TVUPollPath := @FPollPaths[(PC shr 3) and High(FPollPaths)];
  var Valid := (Path.Pairs <> 0) and (Path.PC = PC);
  if Valid then
  begin
    var Bytes := (Path.Pairs + 4) * 8;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    if PS2VectorAVX512 then
      Valid := SamePoll(C.FCode + PC, @Path.Code, Bytes)
    else
{$ENDIF}
      Valid := CompareMem(C.FCode + PC, @Path.Code, Bytes);
  end;
  if not Valid then
    if not MakePollPath(Path^, C.FCode, C.FCodeMask, PC) then
      Exit;
  if ((Path.Guard >= 0) and (Word(VI[Path.Guard]) = Word(VI[0]))) or (Word(VI[Path.Wait]) = Word(VI[0])) then
    Exit;
  Lead := ((4 - Integer((C.S.TPC - Head) shr 3)) and 3) + 2;
  var Total := Lead + Path.Pairs;
  if Total > 32 then
    Exit;
  // A scheduled Single operation can set host inexact where the
  // shorter run used exact Double arithmetic. Keep both original
  // budgets until that sticky bit is set and exceptions are masked.
  if (ReadHostMXCSR and $1FA0) <> $1FA0 then
  begin
    Lead := 0;
    Exit(Total);
  end;
  // The remaining pairs of the wait are branches and empty slots.
  // No result is pending. The next 32-pair run replaces their trace.
  C.S.BranchPending := False;
  C.S.BranchTarget := PC;
  C.S.TPC := PC;
  C.FBranchReg := -1;
  C.FBranchOld := C.FLoadOld;
  C.FClipVisible := C.S.ClipBase;
  Inc(C.S.Cycles, Lead);
  Inc(C.Executed, Lead);
  Result := Total;
end;

procedure TPS2VU0.RunUntilBlockedHeld;

  procedure BlockHere;
  begin
    FBlocked := True;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    if PS2VectorAVX512 then
      SaveBlockedVF(@VF[0], @FBlockVF[0])
    else
{$ENDIF}
      Move(VF[0], FBlockVF[0], SizeOf(FBlockVF));
    Move(VI[0], FBlockVI[0], SizeOf(FBlockVI));
    if FSpinValid then
      NoteProbe;
  end;

begin
  if FBlocked and SameWords(@VI[0], @FBlockVI[0], SizeOf(FBlockVI) div 8) then
    if SameWords(@VF[0], @FBlockVF[0], SizeOf(FBlockVF) div 8) then
    begin
      // The probe's one turn.
      if SpinSkips and SpinKnown then
      begin
        SkipSpin(1);
        NoteProbe;
        Exit;
      end;
      if Spins then
        Exit;
    end
    else if SpinSkips and FSpinValid and FSpinVFFree and (16 mod FSpinPairs = 0) and SpinKnown then
    begin
      // The loop below's first run (16 pairs: whole turns) and Spins' turn.
      SkipSpin(16 div FSpinPairs + 1);
      Move(VF[0], FBlockVF[0], SizeOf(FBlockVF));
      NoteProbe;
      Exit;
    end;
  if FBlocked then
  begin
    var Lead: Integer;
    var Total := LeavePoll(Lead);
    if Total <> 0 then
    begin
      // The first probe starts inside the body and cannot return to
      // its start. The next 32 pairs overwrite the entire trace suffix.
      FBlocked := False;
      FSpinValid := False;
      if Lead = 0 then
      begin
        FCore.Run(16);
        FCore.Run(Total - 16);
      end
      else
      begin
        // FinishPoll follows immediately. Only the complete certified
        // path can use a block scheduled through the final flag drain.
        FCore.RunPairs(Total - Lead, True);
        Inc(FCore.Touched); // The straight part of the probe was a separate run.
      end;
      FinishPoll(Total - 16, 32);
      BlockHere;
      Exit;
    end;
  end;
  FBlocked := False;
  // Short runs first: a released program often goes back to waiting soon.
  var Chunk := 16;
  var Budget := 1000000;
  while FCore.S.Running and (Budget > 0) do
  begin
    FCore.Run(Chunk);
    Dec(Budget, Chunk);
    Chunk := Min(Chunk * 2, 4096);
    if FCore.S.Running and Spins(Chunk) then
    begin
      BlockHere;
      Break;
    end;
  end;
end;

// IBEQ/IBNE falls through to a branch back, with both delay slots empty.
// No register changes until the EE releases the poll at the next interlock.
function TPS2VU0.PollTurn(StopTPC: Cardinal): Boolean;
const
  EmptyPair = UInt64($000002FF8000033C);
  BranchBack = UInt64($000002FF400007FD);
begin
  var C := FCore;
  var PC := C.S.TPC;
  if ((PC and 7) <> 0) or (PC > C.FCodeMask - 31) or ((StopTPC >= PC) and (StopTPC < PC + 32))
    or C.S.BranchPending or C.S.EndPending or C.FKickPending
    or (C.FLoadReg <> -1) or (C.FJitClipCount <> 0) or (C.RunTrace <> nil) or Assigned(C.JitProfile) then
    Exit(False);
  var Code := C.FCode + PC;
  var Op := PCardinal(Code)^;
  if not ((Op shr 25) in [$28, $29]) or (PCardinal(Code + 4)^ <> $2FF)
    or (PUInt64(Code + 8)^ <> EmptyPair) or (PUInt64(Code + 16)^ <> BranchBack)
    or (PUInt64(Code + 24)^ <> EmptyPair) then
    Exit(False);
  var Equal := Word(VI[(Op shr 11) and 15]) = Word(VI[(Op shr 16) and 15]);
  Result := Equal <> ((Op shr 25) = $28);
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
// Store the last whole turns and the four PC/code pairs the next
// probe must still compare, rotated to the final phase of the wait.
procedure PollSuffix(PCs, Words, History, Code: Pointer; Start, Phase: Cardinal);
asm
        .       NOFRAME
        mov     eax, [rsp + 40]
        vmovd   xmm0, eax
        vpbroadcastd xmm0, xmm0
        vmovdqu ymm2, [r9 + rax]
        mov     eax, [rsp + 48]
        test    eax, eax
        jz      @@Zero
        cmp     eax, 2
        je      @@Two
        jb      @@One
        vpermq  ymm2, ymm2, $93
        mov     eax, $10080018
        jmp     @@Store
@@One:
        vpermq  ymm2, ymm2, $39
        mov     eax, $00181008
        jmp     @@Store
@@Two:
        vpermq  ymm2, ymm2, $4E
        mov     eax, $08001810
        jmp     @@Store
@@Zero:
        mov     eax, $18100800
@@Store:
        vmovd   xmm1, eax
        vpmovzxbd xmm1, xmm1
        vpaddd  xmm0, xmm0, xmm1
        vmovdqu [rcx], xmm0
        vmovdqu [rdx], ymm2
        vinserti128 ymm0, ymm0, xmm0, 1
        vmovdqu [r8], ymm0
        vmovdqu [r8 + 32], ymm0
        vmovdqu [r8 + 64], ymm0
        vmovdqu [r8 + 96], ymm0
        vzeroupper
end;
{$ENDIF}

procedure TPS2VU0.FinishPoll(Done, NextChunk: Integer);
begin
  var Left := 64 - Done;
  var Phase := Left and 3;
  var PC := FCore.S.TPC;
  // The poll reads neither Q/P nor the flag queues. Retire results
  // through the last issue and preserve the integer delay history.
  var LastIssue := FCore.S.Cycles + Left + NextChunk - 1;
  var S: PPS2VUState := @FCore.S;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  // The certified body has already drained every flag. Preserve the
  // exact stale slots and use the normal path for a partial horizon.
  if (NextChunk = 32) and PS2VectorAVX512 and FCore.FVectorMemorySafe
    and (S.FlagQCount = 0) and (S.ClipQCount = 0)
    and (FCore.FJitClipCount = 0) and (S.QDelay >= 0) and (S.QDelay <= Left + 32)
    and (S.PDelay = 0) and (PC <= FCore.FCodeMask - 31)
    and ReadyForPoll(@FCore.FReadyAny[0], LastIssue + 1) then
  begin
    FCore.FClipVisible := S.ClipBase;
    FCore.FLoadReg := -1;
    FCore.FBranchReg := -1;
    FCore.FBranchOld := FCore.FLoadOld;
    S.BranchTarget := PC;
    S.TPC := PC + Cardinal(Phase * 8);
    S.BranchPending := Phase = 3;
    if S.QDelay > 0 then
    begin
      S.QDelay := 0;
      S.Q := S.PendingQ;
    end;
    Inc(S.Cycles, Left + 36);
    Inc(FCore.Executed, Left + 36);
    Inc(FSkippedTurns, (Left + 32) div 4 + 1);
    Inc(FCore.Touched, (Left + 1) div 2 + 3 + Ord(Phase = 3));
    PollSuffix(@FSpinPC[0], @FSpinWords[0], @FCore.LoopTrace[32], FCore.FCode, PC, Phase);
    if Phase = 1 then
    begin
      FCore.LoopTrace[61] := FSpinPC[0];
      FCore.LoopTrace[62] := FSpinPC[1];
    end
    else if Phase = 3 then
      FCore.LoopTrace[62] := FSpinPC[1];
    RememberSpin(4, 4, True);
    Exit;
  end;
{$ENDIF}
  if (S.FlagQCount = 4) and (S.ClipQCount = 0) and (FCore.FJitClipCount = 0)
    and (S.FlagQReady[0] <= LastIssue) and (S.FlagQReady[1] <= LastIssue)
    and (S.FlagQReady[2] <= LastIssue) and (S.FlagQReady[3] <= LastIssue) then
  begin
    // Draining a full queue leaves its final entry in every slot.
    S.MACBase := S.FlagQMAC[3];
    S.StatusBase := S.FlagQStatus[3];
    for var K := 0 to 2 do
    begin
      S.FlagQMAC[K] := S.MACBase;
      S.FlagQStatus[K] := S.StatusBase;
      S.FlagQReady[K] := S.FlagQReady[3];
    end;
    S.FlagQCount := 0;
    FCore.FClipVisible := S.ClipBase;
  end
  else
    FCore.FinishFastFlags(0, LastIssue, LastIssue);
  FCore.FBranchReg := -1;
  FCore.FBranchOld := FCore.FLoadOld;
  FCore.S.BranchTarget := PC;
  FCore.S.TPC := PC + Cardinal(Phase * 8);
  FCore.S.BranchPending := Phase = 3;
  FCore.AdvanceCycles(Left + NextChunk);
  Inc(FCore.Executed, Left + NextChunk);
  Inc(FSkippedTurns, (Left + NextChunk) div 4);
  Inc(FCore.Touched, (Left + 1) div 2 + 1);
  for var I := 0 to 3 do
    FSpinPC[I] := PC + Cardinal((I + Phase) and 3) * 8;
  // The run contains whole turns. The final probe then overwrites
  // only the suffix corresponding to each straight part of one turn.
  var TraceAt := Length(FCore.LoopTrace) - NextChunk;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if PS2VectorAVX512 and (NextChunk = 32) then
    TraceTurns(@FSpinPC[0], @FCore.LoopTrace[TraceAt])
  else
{$ENDIF}
    for var I := 0 to NextChunk div 4 - 1 do
      PPS2Reg128(@FCore.LoopTrace[TraceAt + I * 4])^ := PPS2Reg128(@FSpinPC[0])^;
  // Phases 0 and 2 finish on two whole pairs. The other phases
  // end on one pair after a run of three or a delay slot and two.
  var Last := High(FCore.LoopTrace);
  Inc(FCore.Touched, 2);
  case Phase of
    1:
      begin
        FCore.LoopTrace[Last - 2] := FSpinPC[0];
        FCore.LoopTrace[Last - 1] := FSpinPC[1];
      end;
    3:
      begin
        FCore.LoopTrace[Last - 1] := FSpinPC[1];
        Inc(FCore.Touched);
      end;
  end;
  var Drained := (FCore.S.FlagQCount = 0) and (FCore.S.ClipQCount = 0);
  if not Drained then
    FCore.FinishFastFlags(0, FCore.S.Cycles + 3, FCore.S.Cycles + 3);
  Inc(FCore.S.Cycles, 4);
  Inc(FCore.Executed, 4);
  Inc(FSkippedTurns);
  // The four checked pairs cannot change anything but the clock once
  // the queues and scalar units have drained. A restored horizon may
  // still leave VF lanes pending at the start of the final turn.
  if not Drained then
    Exit;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if PS2VectorAVX512 then
  begin
    if not ReadyForPoll(@FCore.FReadyAny[0], FCore.S.Cycles - 4) then
      Exit;
  end
  else
{$ENDIF}
    for var R := 0 to 31 do
      if FCore.FReadyAny[R] > FCore.S.Cycles - 4 then
        Exit;
  for var I := 0 to 3 do
    PUInt64(@FSpinWords[I * 2])^ := PUInt64(FCore.FCode + FSpinPC[I])^;
  RememberSpin(4, 4, True);
end;

// Probe up to 64 pairs for a return to the same TPC and registers. NextChunk
// is the run before the next probe, or zero when probing a blocked program.
function TPS2VU0.Spins(NextChunk: Integer): Boolean;
var
  SavedVF: array[0..31] of TPS2Reg128;
  SavedVI: array[0..15] of Cardinal;
  Before: TPS2VUState;
begin
  FSpinValid := False;
  var TPC := FCore.S.TPC;
  var Acc := FCore.S.ACC;
  var Q := FCore.S.Q;
  var P := FCore.S.P;
  Move(VF[0], SavedVF[0], SizeOf(SavedVF));
  Move(VI[0], SavedVI[0], SizeOf(SavedVI));
  Before := FCore.S;
  var LoadReg := FCore.FLoadReg;
  var BranchReg := FCore.FBranchReg;
  var LoadOld := FCore.FLoadOld;
  var BranchOld := FCore.FBranchOld;
  // (Pairs one at a time, but straight-line ones together: the TPC cannot
  // be back before the last of them. Those of a run are the pairs from the
  // TPC on, see StraightPairs.)
  var Done := 0;
  while Done < 64 do
  begin
    var Step := FCore.StraightPairs(TPC, 64 - Done);
    for var K := 0 to Step - 1 do
      FSpinPC[Done + K] := (FCore.S.TPC + Cardinal(K) * 8) and FCore.FCodeMask;
    FCore.Run(Step);
    Inc(Done, Step);
    if not FCore.S.Running then
      Exit(False);
    if (FCore.S.TPC = TPC) and (FCore.S.Q = Q) and (FCore.S.P = P) and (FCore.S.ACC.Lo = Acc.Lo) and
      (FCore.S.ACC.Hi = Acc.Hi) and SameWords(@VF[0], @SavedVF[0], SizeOf(SavedVF) div 8) and
      SameWords(@VI[0], @SavedVI[0], SizeOf(SavedVI) div 8) then
    begin
      NoteSpin(Done, Before, LoadReg, BranchReg, LoadOld, BranchOld);
      Exit(True);
    end;
    if SpinSkips and (NextChunk >= 4) and (NextChunk <= Length(FCore.LoopTrace)) and ((NextChunk and 3) = 0)
      and (FCore.S.QDelay <= NextChunk) and (FCore.S.PDelay <= NextChunk) and PollTurn(TPC) then
    begin
      // This probe cannot return to its start. Finish it at the exact phase
      // of the poll, then account for the next run of whole turns.
      FinishPoll(Done, NextChunk);
      Exit(True);
    end;
  end;
  Result := False;
end;

// Whether A and B are the same but for the cycle count (the words before and
// after it, their padding included).
function SameState(const A, B: TPS2VUState): Boolean;
begin
  // (Cycles is aligned to 8 bytes, the record's size a multiple of 8.)
  var Head := Integer(NativeInt(@PPS2VUState(nil).Cycles));
  var Tail := Head + SizeOf(Int64);
  Result := SameWords(PUInt64(@A), PUInt64(@B), Head div 8) and
    SameWords(PUInt64(PByte(@A) + Tail), PUInt64(PByte(@B) + Tail), (SizeOf(TPS2VUState) - Tail) div 8);
end;

// Spins' turn of Pairs pairs (FSpinPC) from state Before (and those integer
// unit fields) came back: a known loop (FSpinValid) if it left everything
// as it found it but the cycle count, with nothing pending before or after
// (flag, clip or Q/P results, end, XGKICK, VF results; a branch taken in
// the state is) and none of its pairs touching memory (SpinPair). Every
// turn from that state, at any cycle, then takes the same pairs and cycles
// back to it.
procedure TPS2VU0.NoteSpin(Pairs: Integer; const Before: TPS2VUState; LoadReg, BranchReg: Integer; LoadOld, BranchOld: Cardinal);
begin
  var C := FCore;
  if (C.S.FlagQCount <> 0) or (C.S.ClipQCount <> 0) or (C.S.QDelay <> 0) or (C.S.PDelay <> 0) or
    C.S.EndPending or C.FKickPending or (C.FLoadReg <> LoadReg) or
    (C.FBranchReg <> BranchReg) or (C.FLoadOld <> LoadOld) or (C.FBranchOld <> BranchOld) then
    Exit;
  if not SameState(Before, C.S) then
    Exit;
  // (No VF result was pending at the start; the latest ones the same after:
  // the turn wrote none.)
  for var R := 0 to 31 do
    if C.FReadyAny[R] > Before.Cycles then
      Exit;
  var VFFree := True;
  for var K := 0 to Pairs - 1 do
  begin
    var Lower := PCardinal(C.FCode + FSpinPC[K])^;
    var Upper := PCardinal(C.FCode + FSpinPC[K] + 4)^;
    if not SpinPair(Lower, Upper, VFFree) then
      Exit;
    FSpinWords[K * 2] := Lower;
    FSpinWords[K * 2 + 1] := Upper;
  end;
  RememberSpin(Pairs, C.S.Cycles - Before.Cycles, VFFree);
end;

procedure TPS2VU0.RememberSpin(Pairs: Integer; Cycles: Int64; VFFree: Boolean);
begin
  var C := FCore;
  FSpinPairs := Pairs;
  FSpinCycles := Cycles;
  FSpinState := C.S;
  FSpinLoadReg := C.FLoadReg;
  FSpinBranchReg := C.FBranchReg;
  FSpinLoadOld := C.FLoadOld;
  FSpinBranchOld := C.FBranchOld;
  FSpinVFFree := VFFree;
  FSpinValid := True;
end;

// The core is where the known loop's turn left it (the cycle count aside),
// with nothing pending and the loop's code unchanged: a turn now takes the
// same pairs and cycles back to the same state.
function TPS2VU0.SpinKnown: Boolean;
begin
  Result := False;
  if not FSpinValid then
    Exit;
  var C := FCore;
  if C.FKickPending or (C.FLoadReg <> FSpinLoadReg) or (C.FBranchReg <> FSpinBranchReg) or
    (C.FLoadOld <> FSpinLoadOld) or (C.FBranchOld <> FSpinBranchOld) or not SameState(C.S, FSpinState) then
    Exit;
  for var R := 0 to 31 do
    if C.FReadyAny[R] > C.S.Cycles then
      Exit;
  if not SpinCodeSame then
    Exit;
  Result := True;
end;

// The known loop's code as it was.
function TPS2VU0.SpinCodeSame: Boolean;
begin
  var Code := FCore.FCode;
{$IF DEFINED(CPUX64)}
  if FSpinPairs = 4 then
    Exit((PUInt64(Code + FSpinPC[0])^ = PUInt64(@FSpinWords[0])^) and
      (PUInt64(Code + FSpinPC[1])^ = PUInt64(@FSpinWords[2])^) and
      (PUInt64(Code + FSpinPC[2])^ = PUInt64(@FSpinWords[4])^) and
      (PUInt64(Code + FSpinPC[3])^ = PUInt64(@FSpinWords[6])^));
{$ENDIF}
  for var K := 0 to FSpinPairs - 1 do
    if (PCardinal(Code + FSpinPC[K])^ <> FSpinWords[K * 2]) or
      (PCardinal(Code + FSpinPC[K] + 4)^ <> FSpinWords[K * 2 + 1]) then
      Exit(False);
  Result := True;
end;

procedure TPS2VU0.NoteProbe;
begin
  FProbeKnown := True;
  FProbeTouched := FCore.Touched;
  FProbeTouches := FTouches;
  VFWritten := 0;
end;

// Compare all sixteen VI registers in one reduction, including high bits.
function SameVI(A, B: PUInt64): Boolean;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rcx + 16]
        movdqu  xmm2, [rcx + 32]
        movdqu  xmm3, [rcx + 48]
        movdqu  xmm4, [rdx]
        movdqu  xmm5, [rdx + 16]
        pcmpeqd xmm0, xmm4
        pcmpeqd xmm1, xmm5
        movdqu  xmm4, [rdx + 32]
        movdqu  xmm5, [rdx + 48]
        pcmpeqd xmm2, xmm4
        pcmpeqd xmm3, xmm5
        pand    xmm0, xmm1
        pand    xmm2, xmm3
        pand    xmm0, xmm2
        pmovmskb eax, xmm0
        cmp     eax, $FFFF
        sete    al
end;
{$ELSE}
begin
  Result := SameWords(A, B, 8);
end;
{$ENDIF}

// The mask is nonzero. Most EE transfers set just one bit.
function FirstWrittenVF(Bits: Cardinal): Integer;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
asm
        .       NOFRAME
        bsf     eax, ecx
end;
{$ELSE}
begin
  Result := 0;
  while (Bits and 1) = 0 do
  begin
    Inc(Result);
    Bits := Bits shr 1;
  end;
end;
{$ENDIF}

// Only for VF-independent loops. Each changed register in a run of
// distinct transfers adds a sixteen-pair run before the following probe.
function RefreshVF(VF, Blocked: PPS2Reg128; Written: Cardinal): Integer; inline;
begin
  Result := 0;
  while Written <> 0 do
  begin
    var R := FirstWrittenVF(Written);
    if (VF[R].Lo <> Blocked[R].Lo) or (VF[R].Hi <> Blocked[R].Hi) then
    begin
      Inc(Result);
      Blocked[R] := VF[R];
    end;
    Written := Written and (Written - 1);
  end;
end;

// RunUntilBlockedHeld's probe where nothing but VI and VF registers the EE
// wrote can have changed since the last probe found the known loop (the
// core's state then, cycles aside, the known loop's): what the probe below
// would do when they leave it known, comparing VI and those registers only.
// False: the probe below runs.
function TPS2VU0.KnownProbe: Boolean;
begin
  Result := False;
  if not FProbeKnown or not FBlocked or not SpinSkips or not FSpinValid or (FProbeTouched <> FCore.Touched) or
    (FProbeTouches <> FTouches) then
    Exit;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if PS2VectorAVX512 then
  begin
    if not SameVIWide(@VI[0], @FBlockVI[0]) then
      Exit;
  end
  else
{$ENDIF}
    if not SameVI(@VI[0], @FBlockVI[0]) then
      Exit;
  if not SpinCodeSame then
    Exit;
  var Written := VFWritten;
  var Turns := 1;
  if Written <> 0 then
    if FSpinVFFree and (FSpinPairs = 4) then
    begin
      // One probe even when several registers changed since the last.
      if RefreshVF(@VF[0], @FBlockVF[0], Written) <> 0 then
        Turns := 5;
    end
    else if FSpinVFFree and (16 mod FSpinPairs = 0) then
    begin
      if RefreshVF(@VF[0], @FBlockVF[0], Written) <> 0 then
        Inc(Turns, 16 div FSpinPairs);
    end
    else
      while Written <> 0 do
      begin
        var R := FirstWrittenVF(Written);
        if (VF[R].Lo <> FBlockVF[R].Lo) or (VF[R].Hi <> FBlockVF[R].Hi) then
          Exit;
        Written := Written and (Written - 1);
      end;
  SkipSpin(Turns);
  VFWritten := 0;
  Result := True;
end;

// Turns of the known loop: their cycles and pairs (the state stays).
procedure TPS2VU0.SkipSpin(Turns: Integer);
begin
  Inc(FCore.S.Cycles, Turns * FSpinCycles);
  Inc(FCore.Executed, Turns * FSpinPairs);
  Inc(FSkippedTurns, Turns);
end;

function TPS2VU0.SyncVFPair: Boolean;
begin
  if FCore.S.Running then
    RunUntilBlocked;
  if not FCore.S.Running then
    Exit(True);
  // Only a successful probe can leave this exact certificate. There
  // are no code or register writes before the second VF read.
  Result := SpinSkips and FBlocked and FSpinValid and FProbeKnown and (VFWritten = 0)
    and (FProbeTouched = FCore.Touched) and (FProbeTouches = FTouches);
  if Result then
    SkipSpin(1);
end;

function TPS2VU0.BeginVFTransfers: Boolean;
begin
  Result := FCore.S.Running and FSpinVFFree and (FSpinPairs = 4) and KnownProbe;
end;

// BeginVFTransfers ran the first probe. Each distinct register except
// the last has been seen by one subsequent probe; a changed value adds
// sixteen pairs before that probe. The loop cannot observe VF itself.
procedure TPS2VU0.EndVFTransfers(Written, Last: Cardinal; Count: Integer);
begin
  SkipSpin(Count - 1 + 4 * RefreshVF(@VF[0], @FBlockVF[0], Written));
  VFWritten := Last;
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
function TPS2VU0.VFTransferShadow: PPS2Reg128;
begin
  if ClassType = TPS2VU0 then
    Result := @FBlockVF[0]
  else
    Result := nil;
end;

procedure TPS2VU0.EmitVFChanges(J: TJitAsm; Count: Integer; Last: Cardinal);

  function AtVF(P: Pointer): TJitOp;
  begin
    Result := JMem(jrS1, Integer(NativeInt(P) - NativeInt(@VF[0])));
  end;

begin
  // BeginVFTransfers certified four pairs per turn. S1 points to VF,
  // S3 counts changed registers, and the cycle cost remains live.
  J.Shift(jsShl, jw32, jrS3, 2);
  J.Alu(jaAdd, jw32, JS3, JImm(Count - 1));
  J.Move(jw64, JT0, AtVF(@FSpinCycles));
  J.Multiply64(jrT0, jrS3);
  J.Move(jw64, JT1, JImm(Int64(NativeUInt(FCore))));
  J.Alu(jaAdd, jw64, JMem(jrT1, Integer(NativeInt(@FCore.S.Cycles) - NativeInt(FCore))), JT0);
  J.Move(jw64, JT0, JS3);
  J.Shift(jsShl, jw64, jrT0, 2);
  J.Alu(jaAdd, jw64, JMem(jrT1, Integer(NativeInt(@FCore.Executed) - NativeInt(FCore))), JT0);
  J.Alu(jaAdd, jw64, AtVF(@FSkippedTurns), JS3);
  J.Move(jw32, AtVF(@VFWritten), JImm(Int64(Integer(Last))));
end;
{$ENDIF}

procedure TPS2VU0.Interlock;
begin
  if FCore.S.Running then
    RunUntilBlocked;
end;

procedure TPS2VU0.Sync;
begin
  if FCore.S.Running then
    RunUntilBlocked;
end;

function TPS2VU0.VU1Busy: Boolean;
begin
  if FVU1Domain <> nil then
  begin
    // Running ahead: as the domain had VU1 at the EE time.
    if FVU1Domain.Ahead and Assigned(FVU1Domain.OnAheadBusy) and FVU1Domain.OnAheadBusy(Result) then
      Exit;
  end;
  FVU1Domain.Enter;
  try
    Result := FVU1.Busy(Now);
  finally
    FVU1Domain.Leave;
  end;
end;

procedure TPS2VU0.ResetVU1;
begin
  FVU1Domain.Enter;
  try
    FVU1.Reset;
  finally
    FVU1Domain.Leave;
  end;
end;

function TPS2VU0.Condition: Boolean;
begin
  // CPCOND2: VU0 runs a micro program (or is inside its busy window).
  Result := FCore.Busy(Now);
end;

function TPS2VU0.Now: Int64;
begin
  if Clock <> nil then
    Result := Clock^
  else
    Result := 0;
end;

procedure TPS2VU0.SerializeState(State: TStateArchive);
begin
  Inc(FTouches);
  inherited SerializeState(State);
  FCore.SerializeState(State);
end;

// (Macro operations then find the host rounding as the EE leaves it: the
// routines for it chosen once, not for each.)
procedure TPS2VU0.RunStarts;
begin
  FCore.CheckMath;
  FCore.FMacroMathKnown := True;
end;

procedure TPS2VU0.RunEnds;
begin
  FCore.FMacroMathKnown := False;
end;

// (The EE calls it while it runs: FMath is for its rounding then.)
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
// Keep the original callable two-argument ABI for EE and native callers.
// Only the four slots used by this macro compiler need saving here.
function InvokeMacroBatchKeeping(Batch: PPS2VUMacroBatch; Stop: PBoolean): NativeUInt;
asm
  .PARAMS 4
  .SAVENV XMM6
  .SAVENV XMM7
  .SAVENV XMM8
  .SAVENV XMM9
  mov rax, [rcx]
  mov rcx, [rcx + 8]
  call rax
end;
{$ENDIF}

function TPS2VU0.MacroBatchRoutine(const Ops: array of Cardinal; out Count: Integer; out Target: Pointer; out Running: PBoolean): Pointer;
begin
  Target := FCore;
  Running := @FCore.S.Running;
  Count := 0;
  Result := nil;
  if FCore.UseJit then
  begin
    var Batch := FCore.MacroBatchCode(Ops, Count);
    if Batch <> nil then
    begin
      Result := Batch.Code;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      if Batch.Keeping then
      begin
        Target := Batch;
        Result := @InvokeMacroBatchKeeping;
      end;
{$ENDIF}
    end;
  end;
end;

function TPS2VU0.EmitIdleMacro(J: TJitAsm; Op: Cardinal; Arithmetic: Boolean; Slow: TJitLabel): Boolean;
begin
  Result := False;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  var C := FCore;
  if (ClassType <> TPS2VU0) or not C.FUseJit or not C.FVectorMemorySafe or not J.HasVectors
    or (C.FKeepCount <> 0) or C.FKeepWriteBack or C.FEmitMacroFlags or C.FEmitLazyFlags
    or C.FLazyPending or (C.FForwardVF <> 0) or Assigned(C.JitProfile) then
    Exit;
  var F := Op and $3F;
  var Special := F >= $3C;
  if Special then
    F := ((Op shr 4) and $7C) or (Op and 3);
  var Select := not Special and (F in [$10..$17, $1D, $1F, $2B, $2F]);
  var Fixed := Special and (F in [$10..$17]);
  var Transfer := Special and (F in [$30, $31, $3B]);
  var Divide := Special and (F in [$38, $3A]);
  var Clip := Special and (F = $1F);
  var Native, Model, Params: Pointer;
  if not Arithmetic then
  begin
    if not (Select or Fixed or Transfer or Clip or Divide or (Special and (F in [$1D, $2F]))) then
      Exit;
    if Select and (PS2RegisterSelectNative(True) = nil) then
      Exit;
    if Fixed and ((J.VectorKeepCount = 0) or not PS2RegisterFixed(F, Native, Model, Params)) then
      Exit;
  end;
  var Mask := VectorLaneMask((Op shr 21) and 15);
  var Fs := Integer((Op shr 11) and 31);
  var Dest := Integer((Op shr 16) and 31);
  J.Move(jw64, JS3, JSelf);
  J.Move(jw64, JSelf, JImm(NativeInt(C)));
  var Active := J.NewLabel;
  var Done := J.NewLabel;
  J.Branch(jcNe, jw8, JMem(jrSelf, Integer(NativeInt(@C.S.Running) - NativeInt(C))), JImm(0), Active);
  J.Move(jw64, JS0, JImm(NativeInt(@VF[0])));
  var Saved := C.FJit;
  C.FJit := J;
  try
    if Arithmetic then
      C.EmitMacroOperation(Op)
    else
    begin
      // These non-arithmetic operations originally passed through Execute
      // and Macro. Preserve both witnesses, even for an empty write mask.
      J.Alu(jaAdd, jw64, JMem(jrSelf, Integer(NativeInt(@C.Touched) - NativeInt(C))), JImm(1));
      J.Alu(jaAdd, jw64, JMem(jrS0, Integer(NativeInt(@FTouches) - NativeInt(@VF[0]))), JImm(1));
      if Select then
      begin
        Dest := Integer((Op shr 6) and 31);
        if not C.EmitRegisterSelect(Op) then
          raise EInvalidOpException.Create('VU0: select unavailable');
      end
      else if Clip then
      begin
        // Macro CLIP publishes both the result and its base immediately.
        // No microprogram event or scratch queue slot is changed.
        var Current := JMem(jrSelf, Integer(NativeInt(@C.S.Clip) - NativeInt(C)));
        var Base := JMem(jrSelf, Integer(NativeInt(@C.S.ClipBase) - NativeInt(C)));
        J.Call(@PS2Clip3, [JAddr(jrS0, Fs * 16), JAddr(jrS0, Dest * 16), JAddr(jrSelf, Base.Disp)]);
        J.Move(jw32, JT0, Current);
        J.Shift(jsShl, jw32, jrT0, 6);
        J.Alu(jaOr, jw32, JT0, Base);
        J.Alu(jaAnd, jw32, JT0, JImm($FFFFFF));
        J.Move(jw32, Current, JT0);
        J.Move(jw32, Base, JT0);
        Dest := 0;
      end
      else if Divide then
      begin
        // Neither operand reads the previous Q. Both instructions replace
        // it and leave their result in PendingQ as well as Q.
        var Status := JMem(jrSelf, Integer(NativeInt(@C.S.Status) - NativeInt(C)));
        var Routine: Pointer := @VUScalarQuotient;
        if F = $3A then
          Routine := @VUScalarRootQuotient;
        J.Alu(jaAnd, jw32, Status, JImm(Integer(not Cardinal($30))));
        J.Call(Routine, [JAddr(jrS0, Fs * 16 + Integer((Op shr 21) and 3) * 4),
          JAddr(jrS0, Dest * 16 + Integer((Op shr 23) and 3) * 4), JAddr(jrSelf, Status.Disp)]);
        J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@C.S.PendingQ) - NativeInt(C))), JT0);
        J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@C.S.Q) - NativeInt(C))), JT0);
        J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@C.S.QDelay) - NativeInt(C))), JImm(0));
        Dest := 0;
      end
      else if (F = $2F) or (F = $3B) then
        Dest := 0
      else
      begin
        J.VectorLoad(jv0, JMem(jrS0, Fs * 16));
        if Fixed then
        begin
          // Macro mode converts only the requested lanes. Inactive bits
          // must not raise a host inexact exception on either conversion.
          if Mask <> 15 then
          begin
            J.VectorAlu(jvaXor, jv1, jv1);
            J.VectorBlend(jv0, jv1, 15 xor Mask);
          end;
          J.VectorCall(Native, Model, JImm(NativeInt(Params)));
        end
        else if F = $1D then
        begin
          J.Move(jw32, JT0, JImm($7FFFFFFF));
          J.VectorBroadcast(jv1, JT0);
          J.VectorAlu(jvaAnd, jv0, jv1);
        end
        else if F = $31 then
          J.VectorShuffle(jv0, jv0, $39);
      end;
      if Transfer then
      begin
        // A pending scalar result lands before a lower macro commits VF.
        var Landed := J.NewLabel;
        var Delay := JMem(jrSelf, Integer(NativeInt(@C.S.QDelay) - NativeInt(C)));
        J.Branch(jcLe, jw32, Delay, JImm(0), Landed);
        J.Move(jw32, JT0, JMem(jrSelf, Integer(NativeInt(@C.S.PendingQ) - NativeInt(C))));
        J.Move(jw32, JMem(jrSelf, Integer(NativeInt(@C.S.Q) - NativeInt(C))), JT0);
        J.Move(jw32, Delay, JImm(0));
        J.Bind(Landed);
      end;
      if (Dest <> 0) and (Mask <> 0) then
        J.VectorStore(JMem(jrS0, Dest * 16), jv0, Mask);
    end;
  finally
    C.FJit := Saved;
  end;
  J.Move(jw64, JSelf, JS3);
  J.Jump(Done);
  J.Bind(Active);
  J.Move(jw64, JSelf, JS3);
  J.Jump(Slow);
  J.Bind(Done);
  Result := True;
{$ENDIF}
end;

function TPS2VU0.MacroRoutine(Op: Cardinal; out Target: Pointer; out Running: PBoolean): Pointer;
begin
  Target := FCore;
  Running := @FCore.S.Running;
  Result := nil;
  if FCore.UseJit then
    Result := FCore.MacroCode(Op);
end;

function TPS2VU0.RunningFlag: PBoolean;
begin
  Result := @FCore.S.Running;
end;

{ TPS2VU1 }

constructor TPS2VU1.Create(Code, Data: PByte);
begin
  inherited Create;
  FCore := TPS2VUCore.Create(1, @FVF, @FVI, Code, Data, $4000, $4000);
  Reset;
end;

destructor TPS2VU1.Destroy;
begin
  FCore.Free;
  inherited;
end;

procedure TPS2VU1.Reset;
begin
  FillChar(FVF, SizeOf(FVF), 0);
  FillChar(FVI, SizeOf(FVI), 0);
  FCore.Reset;
end;

procedure TPS2VU1.SaveDomain(out C: TPS2VU1Saved);
begin
  C.VF := FVF;
  C.VI := FVI;
  FCore.SaveRun(C.Core);
end;

procedure TPS2VU1.RestoreDomain(const C: TPS2VU1Saved);
begin
  FVF := C.VF;
  FVI := C.VI;
  FCore.RestoreRun(C.Core);
end;

procedure TPS2VU1.SerializeState(State: TStateArchive);
begin
  State.Field(FVF, SizeOf(FVF));
  State.Field(FVI, SizeOf(FVI));
  FCore.SerializeState(State);
end;

initialization
  for var MAC := 0 to High(MACGroups) do
  begin
    MACGroups[MAC] := Ord((MAC and $000F) <> 0) or
      (Ord((MAC and $00F0) <> 0) shl 1) or
      (Ord((MAC and $0F00) <> 0) shl 2) or
      (Ord((MAC and $F000) <> 0) shl 3);
    {$IFDEF PS2_CHECKED}
    // Exhaustively check against the former generated shift/OR reduction.
    var Fold := Cardinal(MAC);
    Fold := Fold or (Fold shr 1);
    Fold := Fold or (Fold shr 2);
    Fold := Fold and $1111;
    Fold := Fold or (Fold shr 3);
    Fold := Fold or (Fold shr 6);
    Fold := Fold and $F;
    if MACGroups[MAC] <> Fold then
      raise Exception.Create('MAC/status lookup differs from the reference reduction');
    {$ENDIF}
  end;

end.
