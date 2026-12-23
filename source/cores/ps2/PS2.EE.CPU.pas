unit PS2.EE.CPU;

// Emotion Engine core (Toshiba R5900): MIPS III/IV integer set with 128-bit
// GPRs and the multimedia instructions (MMI), HI1/LO1 pipeline, SA register,
// COP0 with 48-entry TLB, exceptions and interrupts, the single-precision FPU
// (COP1, not IEEE: no NaN/infinity, round toward zero, denormals as zero) and
// the COP2 transfer instructions to VU0 (TEECop2).
// Instructions are decoded once into blocks (up to a branch and its delay
// slot, the end of a 4 KiB page or an instruction that changes the machine
// state) and run through per-operation handler pointers; a block remembers its
// last two successors. Blocks are validated against write generations of
// their code pages.
// References: EE Core User's Manual, EE Core Instruction Set Manual (PS2
// Linux Kit), ps2tek. Define PS2_CHECKED for range/overflow checks.
{$IFDEF PS2_CHECKED}
  {$Q+}
  {$R+}
{$ELSE}
  {$O+}
  {$Q-}
  {$R-}
{$ENDIF}
{$EXCESSPRECISION OFF}
{$POINTERMATH ON}

interface

uses
  System.SysUtils, System.Classes, System.Math, System.Generics.Collections,
  Core.Snapshots, HW.JIT, PS2.Types;

const
  EEExcInterrupt = 0;
  EEExcMod = 1;
  EEExcTLBL = 2;
  EEExcTLBS = 3;
  EEExcAdEL = 4;
  EEExcAdES = 5;
  EEExcSyscall = 8;
  EEExcBreak = 9;
  EEExcReserved = 10;
  EEExcUnusable = 11;
  EEExcOverflow = 12;
  EEExcTrap = 13;
  C0Index = 0;
  C0Random = 1;
  C0EntryLo0 = 2;
  C0EntryLo1 = 3;
  C0Context = 4;
  C0PageMask = 5;
  C0Wired = 6;
  C0BadVAddr = 8;
  C0Count = 9;
  C0EntryHi = 10;
  C0Compare = 11;
  C0Status = 12;
  C0Cause = 13;
  C0EPC = 14;
  C0PRId = 15;
  C0Config = 16;
  C0BadPAddr = 23;
  C0Debug = 24;
  C0Perf = 25;
  C0TagLo = 28;
  C0TagHi = 29;
  C0ErrorEPC = 30;
  EESRIE = $00000001;
  EESREXL = $00000002;
  EESRERL = $00000004;
  EESRKSU = $00000018;
  EESRIM2 = $00000400;
  EESRIM3 = $00000800;
  EESRIM7 = $00008000;
  EESREIE = $00010000;
  EESREDI = $00020000;
  EESRBEV = $00400000;
  EECauseIP2 = $00000400;
  EECauseIP3 = $00000800;
  EECauseIP7 = $00008000;
  EECauseBD = $80000000;
  EEPageCount = $100000;

  // FCR31 flags.
  FCRCondition = $00800000;
  FCRInvalid = $00020000;
  FCRDivide = $00010000;
  FCROverflow = $00008000;
  FCRUnderflow = $00004000;
  FCRStickyInvalid = $00000040;
  FCRStickyDivide = $00000020;
  FCRStickyOverflow = $00000010;
  FCRStickyUnderflow = $00000008;

type
  TEECPU = class;

  // Physical accesses outside the direct pages (MMIO). Sizes 1, 2, 4, 8.
  TEEBus = class abstract
  public
    function Read(Address: Cardinal; Size: Integer): UInt64; virtual; abstract;
    procedure Write(Address: Cardinal; Value: UInt64; Size: Integer); virtual; abstract;
    procedure Read128(Address: Cardinal; out Value: TPS2Reg128); virtual;
    procedure Write128(Address: Cardinal; const Value: TPS2Reg128); virtual;
    // Host memory of physical 4 KiB page Page (nil: MMIO) and its write
    // generation counter (never nil).
    function PagePointer(Page: Cardinal; Writing: Boolean): PByte; virtual; abstract;
    function PageGeneration(Page: Cardinal): PCardinal; virtual; abstract;
    // Ordinary RAM owned by the EE, without device callbacks or concurrent
    // writes while a native EE block runs. Other bus implementations decline.
    function IsEERAM(Address: PByte; Size: NativeUInt): Boolean; virtual;
    // The DMAC's CPCOND0 input for BC0F/BC0T.
    function CPCond0: Boolean; virtual;
  end;

  // VU0 as coprocessor 2: its registers and the macro instructions. The base
  // class keeps the registers only; PS2.VU executes the operations.
  TEECop2 = class
  public
    VF: array[0..31] of TPS2Reg128;
    VI: array[0..31] of Cardinal;
    // The VF registers written from outside the coprocessor's methods (the
    // EE's LQC2 and QMTC2: bit N for VF[N]) since it last cleared them.
    VFWritten: Cardinal;
    constructor Create;
    procedure Reset; virtual;
    function ReadControl(Index: Integer): Cardinal; virtual;
    procedure WriteControl(Index: Integer; Value: Cardinal); virtual;
    // A COP2 operation (bit 25 set); False: reserved instruction.
    function Execute(Op: Cardinal): Boolean; virtual;
    // Interlocked transfers wait for a running VU0 micro program.
    procedure Interlock; virtual;
    // Transfers without interlock, BC2F/BC2T and LQC2/SQC2 see a running
    // micro program as far as it can get: it runs alongside the EE.
    procedure Sync; virtual;
    // BC2F/BC2T condition.
    function Condition: Boolean; virtual;
    procedure SerializeState(State: TStateArchive); virtual;
    // The EE runs (rounding toward zero, which its operations keep) from
    // RunStarts to RunEnds.
    procedure RunStarts; virtual;
    procedure RunEnds; virtual;
    // A macro operation (Execute's Op) as generated code the EE's code may
    // call instead, with Target as its argument, while Running^ is False;
    // nil: none.
    function MacroRoutine(Op: Cardinal; out Target: Pointer; out Running: PBoolean): Pointer; virtual;
    function EmitIdleMacro(J: TJitAsm; Op: Cardinal; Arithmetic: Boolean; Slow: TJitLabel): Boolean; virtual;
    // A native arithmetic prefix, returning zero on completion or the
    // number of operations retired when ExitRequest becomes set.
    function MacroBatchRoutine(const Ops: array of Cardinal; out Count: Integer; out Target: Pointer; out Running: PBoolean): Pointer; virtual;
    // True while a micro program runs (the transfers' Sync and Interlock
    // then wait for it); nil: unknown (the EE's code calls the handlers).
    function RunningFlag: PBoolean; virtual;
    // Run the first sync and report whether it also counted the next.
    function SyncVFPair: Boolean; virtual;
    // Begin runs the first sync only if a sequence of VF writes can
    // defer its remaining probes. End leaves the final transfer pending.
    function BeginVFTransfers: Boolean; virtual;
    procedure EndVFTransfers(Written, Last: Cardinal; Count: Integer); virtual;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    // A non-nil shadow is stable for the lifetime of the generated code.
    // Only update observed destinations after BeginVFTransfers succeeds.
    function VFTransferShadow: PPS2Reg128; virtual;
    procedure EmitVFChanges(J: TJitAsm; Count: Integer; Last: Cardinal); virtual;
{$ENDIF}
  end;

  // Called for SYSCALL with the HLE kernel (PC is already past it), and for
  // the HLE trap instruction (opcode $3B, Index in the low 26 bits).
  TEESyscallHook = procedure(CPU: TEECPU) of object;

  TEETrapHook = procedure(CPU: TEECPU; Index: Cardinal) of object;
  // The run reached its deadline at a block boundary: True when it goes on
  // (the deadline was moved past Now) instead of returning.

  TEEDeadlineHook = function: Boolean of object;

  TEETLBEntry = record
    PageMask, EntryHi, EntryLo0, EntryLo1: Cardinal;
  end;

  PEEInst = ^TEEInst;

  TEEHandler = function(CPU: TEECPU; I: PEEInst): Boolean;
  // A 128-bit multimedia operation on whole registers: R from A (rs) and B
  // (rt), Sa its shift amount (EEMMIKernel).

  TEEMMIKernel = procedure(A, B, R: PPS2Reg128; Sa: NativeUInt);

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  TEEFloatWave = packed record
    SourceA, SourceB, Subtract, ToLow, ToHigh: array[0..15] of Cardinal;
    LowMask, HighMask, Active, Last, Multiply: Cardinal;
  end;
  PEEFloatWave = ^TEEFloatWave;
  TEEFloatTerms = array of record
    A, B, Dest, Op: Integer;
  end;
  TEEFloatWaves = array of TEEFloatWave;
  TEEFloatMappedValue = record
    Kind, Index: Integer;
  end;
  TEEFloatMappedSlot = record
    Kind, Index, Slot: Integer;
  end;
  TEEFloatStagedSpan = record
    Base, First, Last: Integer;
  end;
  TEEFloatStagedWord = record
    Base, Offset, Value: Integer;
  end;
  TEEFloatStageSlot = record
    Slot, Value: Integer;
  end;
  TEEFloatStage = record
    Inputs, Outputs: TArray<TEEFloatStageSlot>;
    Waves: TEEFloatWaves;
  end;
  TEEFloatMappedPlan = record
    ReadBase, WriteBase, ReadMin, ReadMax, WriteMin, WriteMax: Integer;
    Instructions, Terms, WaveCount: Integer;
    Inputs, Outputs: TArray<TEEFloatMappedSlot>;
    Waves: TEEFloatWaves;
    StageReads, StageWrites: TArray<TEEFloatStagedSpan>;
    StageInputs, StageStores: TArray<TEEFloatStagedWord>;
    StageFPRs: TArray<TEEFloatStageSlot>;
    Stages: TArray<TEEFloatStage>;
  end;
  PEEFloatMappedPlan = ^TEEFloatMappedPlan;
{$ENDIF}

  TEEInst = record
    Handler: Pointer;
    Imm: Cardinal;
    Addr: Cardinal;
    Op: Cardinal;
    S, T, D: TPS2RegIndex;
    Sa: Byte;
    Flags: Byte;
  end;

  // A load of a polling block: from Address (Base -1) or GPR[Base] + Address.
  TEEPollLoad = record
    Base: ShortInt;
    Address: Cardinal;
  end;

  PEEBlock = ^TEEBlock;

  TEEChainTarget = record
    Target: PEEBlock;
    Allowed: Boolean;
  end;

  PEEChainTarget = ^TEEChainTarget;
  TEEChainTargets = array[0..2] of TEEChainTarget;

  TEEChainExit = record
    Targets: TEEChainTargets;
    Checked, Link, Back: Pointer;
  end;

  PEEChainExit = ^TEEChainExit;

  TEEBlock = record
    PC: Cardinal;
    Count: Integer;
    Insts: PEEInst;
    Code: PCardinal;
    GenPtr, GenPtr2: PCardinal;
    Gen, Gen2: Cardinal;
    Next: PEEBlock;
    Link: array[0..1] of PEEBlock;
    // Only NOPs and an unconditional branch back to PC with a NOP in its
    // delay slot: running it changes nothing but time.
    Spin: Boolean;
    // Its generated code (UseJit; nil: none yet), where blocks chained to it
    // enter that code, and how often it ran before.
    Native, NativeInner, NativeCarried: Pointer;
    CarriedKey: Cardinal;
    Heat: Integer;
    // The compiled blocks its code goes on to after its last instruction:
    // where its branch went (0), past its end (1).
    Chain: array[0..1] of PEEBlock;
    // Other validated targets of each exit; a denied target returns to
    // RunBlocks for its original polling/countdown checks.
    ChainExits: array[0..1] of TEEChainExit;
    // Only polls (FindPoll): a conditional branch back to PC ends it, and a
    // turn computes the same from the same memory; its loads. With the block
    // before it (PollsWith): PollFirst, whether the two are such a turn
    // (their loads then in PollLoads).
    Poll, PollPair: Boolean;
    PollFirst: PEEBlock;
    PollLoadCount: Integer;
    PollLoads: array[0..3] of TEEPollLoad;
    // Only counts down to its exit (FindCountdown): CountKind 1, a register
    // (CountReg) by ADDIU or DADDIU (CountWide) of -1, before its branch or
    // in the delay slot (CountAfter); 2, a word at GPR[CountBase] +
    // CountOffset, loaded into CountReg, decremented, stored and loaded into
    // CountReg2 (ADDIU, before the branch). The branch goes on while the
    // counter (or CountReg2) is not GPR[CountCmp] (BNE), or is above zero
    // (BGTZ, CountCmp 255).
    CountKind, CountReg, CountReg2, CountBase, CountCmp: Byte;
    CountWide, CountAfter: Boolean;
    CountOffset: Cardinal;
    // Kind 3: BGTZ with a negative word increment, possibly trapping.
    CountStep: Word;
    // Counted inclusive word / exclusive halfword scans. The original
    // taken edge retires only complete mapped turns before the deadline.
    ScanKind, ScanSource, ScanTemp, ScanCounter, ScanDest, ScanValue, ScanPred: Byte;
    ScanBound: SmallInt;
  end;

  TEEPageMap = array[0..EEPageCount - 1] of PByte;

  PEEPageMap = ^TEEPageMap;

  TEEGenMap = array[0..EEPageCount - 1] of PCardinal;

  PEEGenMap = ^TEEGenMap;

  TEEPhysMap = array[0..EEPageCount - 1] of Cardinal;

  PEEPhysMap = ^TEEPhysMap;

  TEEState = record
    GPR: array[TPS2RegIndex] of TPS2Reg128;
    HI, LO: TPS2Reg128;
    SA: Cardinal;
    PC: Cardinal;
    COP0: array[0..31] of Cardinal;
    FPR: array[0..31] of Cardinal;
    ACC, FCR31: Cardinal;
    TLB: array[0..47] of TEETLBEntry;
    CountBase: Int64;
    PCCR, PCR0, PCR1: Cardinal;
    PerfBase: Int64;
  end;

  TEEJitRegisters = array[TPS2RegIndex] of TJitReg;

  PEEJitFallback = ^TEEJitFallback;

  TEEJitFallback = record
    Inst: PEEInst;
    Slow, Resume: TJitLabel;
    Registers: TEEJitRegisters;
    Dirty: Cardinal;
  end;

  TEECarriedPage = record
    Key: Cardinal;
    LoopWords: array[0..31] of Cardinal;
  end;

  TEECPU = class
  private
    const
      BlockBuckets = 16384;
      BlockChunkSize = 1024;
      InstChunkSize = 16384;
      MaxBlockInsts = 256;
{$IFDEF CPU64BITS}
      MaxBlocks = 131072;
      MaxInstChunks = 128;
{$ELSE}
      MaxBlocks = 32768;
      MaxInstChunks = 32;
{$ENDIF}
      // FPhys entries: physical page shl 12 or these flags.
      PhysPresent = 1;
      PhysValid = 2;
      PhysDirty = 4;
      PhysScratch = 8;
      // Stop codes of a handler that returned True.
      StopLeave = 1;
      StopPC = 2;
      StopSkip = 3;
      // TEEInst.Flags.
      IFSlot = 1;
      IFBranch = 2;
      IFEnd = 4;
      IFLikely = 8;
  private
    FBus: TEEBus;
    FCop2: TEECop2;
    FScratch: PByte;
    FScratchGen: array[0..3] of Cardinal;
    FReadMap, FWriteMap: PEEPageMap;
    FGenMap: PEEGenMap;
    FPhys: PEEPhysMap;
    FDummyGen: Cardinal;
    // An interrupt pending, an exit asked for, the code writer full (the
    // blocks are cleared at the next one) and a reset of the code owed (it
    // waits for the code running to return): together, which generated code
    // looks at after each block at once.
    FIntPending, FExitRequest, FJitFull, FJitResetPending: Boolean;
    // A newly pending interrupt is taken after one more block (code polling
    // INTC_STAT sees the cause bit before the handler acknowledges it).
    FIntDelay: Boolean;
    FInt0, FInt1: Boolean;
    FIntBlock: Boolean;
    FStop: Byte;
    FBranchTaken: Boolean;
    FBranchTarget: Cardinal;
    FBlockHead: array[0..BlockBuckets - 1] of PEEBlock;
    FBlockChunks: TArray<TArray<TEEBlock>>;
    FInstChunks: TArray<TArray<TEEInst>>;
    FCodeChunks: TArray<TArray<Cardinal>>;
    FBlockCount, FInstChunk, FInstUsed, FCodeChunk, FCodeUsed: Integer;
    FBlockGen: Cardinal;
    FBlocksBuilt: Int64;
    FSingle: array[0..1] of TEEInst;
    FOnSyscall: TEESyscallHook;
    FOnTrap: TEETrapHook;
    FOnDeadline: TEEDeadlineHook;
    // Blocks as generated code (HW.JIT, UseJit): the writer, whether code is
    // running (a reset of the code waits for it to return), no writer to be
    // had; whether the code made since the last reset leaves to RunBlocks
    // after each block for the diagnostics (WatchPtr, BlockProfile).
    FJit: TJitAsm;
    FUseJit, FInJit, FJitFailed, FJitDiagnostics: Boolean;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    FJitFloatPlans: TList<TEEFloatWaves>;
    FJitMappedPlans: TList<TArray<TEEFloatMappedPlan>>;
{$ENDIF}
    // Multimedia operations decoded to their kernels (EEMMIKernel).
    FMMIKernels: Boolean;
    FJitBlocks, FJitCompiles, FJitResets: Int64;
    // The block whose code ran last (its predecessors' time is counted).
    FJitLast: PEEBlock;
    FJitChainDispatch: Pointer;
    FJitCarriedPages: TDictionary<Cardinal, TEECarriedPage>;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    function JitEmitFloatRegion(B: PEEBlock; First: Integer): Integer;
    function SyncVFPair: Boolean;
    function JitReadVFPair(B: PEEBlock; First: Integer): Boolean;
    function JitEmitStoreSpan(B: PEEBlock; First: Integer; out Done: TJitLabel): Integer;
    function JitEmitVFTransfers(B: PEEBlock; First: Integer; out Done: TJitLabel): Integer;
    function BeginVFRegisters: Boolean;
    function BeginVFTransfers(Base, Offset, Bytes: Integer): PByte;
    function BeginVFAddress(Value: Cardinal; Offset, Bytes: Integer): PByte;
    procedure EndVFControl(Written: Cardinal; Count: Integer; I: PEEInst);
    procedure EndVFTransfers(Written, Last: Cardinal; Count: Integer);
    function JitMappedFloatPlan(B: PEEBlock; First: Integer; out Past: Integer): PEEFloatMappedPlan;
    function MappedMemoryStable(P: PByte; Size: NativeUInt): Boolean;
    function RunMappedFloatRegion(Plan: PEEFloatMappedPlan): Boolean;
    function RunStagedFloatRegion(Plan: PEEFloatMappedPlan): Boolean;
{$ENDIF}
    function JitCompile(B: PEEBlock): Pointer;
    function JitEmitMacroBatch(B: PEEBlock; First: Integer; const Stops: TArray<TJitLabel>; out Done: TJitLabel): Integer;
    procedure JitEmitChainDispatch;
    procedure JitEmitChain(B: PEEBlock; K: Integer; const Registers: TEEJitRegisters; Kept: Cardinal; Skipped: TJitLabel = -1);
    function JitLink(B: PEEBlock; K: Integer): Pointer;
    function PollCode(const Blocks: array of PEEBlock; LoopPC: Cardinal; var Loads: array of TEEPollLoad; out LoadCount: Integer): Boolean;
    procedure FindPoll(B: PEEBlock);
    procedure FindCountdown(B: PEEBlock);
    procedure SkipCountdown(B: PEEBlock);
    procedure FindPrefixScan(B: PEEBlock);
    procedure JitPrefixScan(B: PEEBlock);
    function PollsWith(First, Second: PEEBlock): Boolean;
    function PollQuiet(B: PEEBlock): Boolean;
    function JitRegisterAccess(I: PEEInst; out A, B, Dest: Integer; Extended: Boolean): Boolean;
    function JitCarriedAccess(I: PEEInst; out A, B, Dest: Integer): Boolean;
    function JitCarriedPageKey(PC: Cardinal): Cardinal;
    function JitCarriedRegisters(B: PEEBlock; out Registers: TEEJitRegisters; out Kept: Cardinal): Cardinal;
    function JitEmitOwn(I: PEEInst; var Stop: TJitLabel; const Registers: TEEJitRegisters; Dirty: Cardinal;
      var Fallback: TEEJitFallback; FallThrough: TJitLabel = -1): Boolean;
    procedure JitStop(I: PEEInst);
    procedure MapRange(VBase, Size, Phys: Cardinal; Flags: Cardinal);
    procedure UnmapRange(VBase, Size: Cardinal);
    procedure MapTLBEntry(Index: Integer);
    procedure EntryRange(const E: TEETLBEntry; out Base, Size: Cardinal);
    procedure RebuildTLBRange(Base, Size: Cardinal);
    procedure UpdateInterrupts; inline;
    function Decode(Op, Address: Cardinal; var I: TEEInst): Boolean;
    procedure ClearBlocks;
    function FindBlock(PC: Cardinal): PEEBlock;
    function BuildBlock(PC: Cardinal): PEEBlock;
    function BlockValid(B: PEEBlock): Boolean;
    function Execute(Insts: PEEInst; Count: Integer; out Next: Cardinal): Integer;
    procedure RunBlocks;
    procedure LogWatch(PC: Cardinal);
    procedure FetchFault(PC: Cardinal);
    function GetCount: Cardinal;
    function ReadCOP0(Index: Integer; Op: Cardinal): Cardinal;
    procedure WriteCOP0(Index: Integer; Op, Value: Cardinal);
    function PerfCounter(Which: Integer): Cardinal;
    procedure SetPerfCounter(Which: Integer; Value: Cardinal);
    // Exceptions: set COP0, PC and FStop; return True.
    function Raise_(I: PEEInst; Code: Cardinal): Boolean;
    function AddressFault(I: PEEInst; Address, Code: Cardinal): Boolean;
    function LoadSlow(I: PEEInst; A: Cardinal; Size: Integer; out V: UInt64): Boolean;
    function StoreSlow(I: PEEInst; A: Cardinal; Size: Integer; V: UInt64): Boolean;
    function Load128(I: PEEInst; A: Cardinal; out V: TPS2Reg128): Boolean;
    function Store128(I: PEEInst; A: Cardinal; const V: TPS2Reg128): Boolean;
    function Translate(I: PEEInst; A: Cardinal; Writing: Boolean; out Phys: Cardinal): Boolean;
    function FPUResult(D: Double; Overflow, Underflow: Cardinal): Cardinal;
    function FAdd(A, B: Cardinal): Cardinal;
    function FMul(Fs, Ft: Cardinal): Cardinal;
    function FPUDivide(A, B: Cardinal): Cardinal;
    function FPURoot(V: Cardinal): Cardinal;
    function MultiplyAdd(I: PEEInst; Op: Cardinal): Boolean;
  public
    // Operation handlers (TEEHandler); True stops the block.
    function OpNOP(I: PEEInst): Boolean;
    function OpReserved(I: PEEInst): Boolean;
    function OpFetchFault(I: PEEInst): Boolean;
    function OpSLL(I: PEEInst): Boolean;
    function OpSRL(I: PEEInst): Boolean;
    function OpSRA(I: PEEInst): Boolean;
    function OpSLLV(I: PEEInst): Boolean;
    function OpSRLV(I: PEEInst): Boolean;
    function OpSRAV(I: PEEInst): Boolean;
    function OpDSLL(I: PEEInst): Boolean;
    function OpDSRL(I: PEEInst): Boolean;
    function OpDSRA(I: PEEInst): Boolean;
    function OpDSLLV(I: PEEInst): Boolean;
    function OpDSRLV(I: PEEInst): Boolean;
    function OpDSRAV(I: PEEInst): Boolean;
    function OpJR(I: PEEInst): Boolean;
    function OpJALR(I: PEEInst): Boolean;
    function OpMOVZ(I: PEEInst): Boolean;
    function OpMOVN(I: PEEInst): Boolean;
    function OpSYSCALL(I: PEEInst): Boolean;
    function OpBREAK(I: PEEInst): Boolean;
    function OpMFHI(I: PEEInst): Boolean;
    function OpMTHI(I: PEEInst): Boolean;
    function OpMFLO(I: PEEInst): Boolean;
    function OpMTLO(I: PEEInst): Boolean;
    function OpMULT(I: PEEInst): Boolean;
    function OpMULTU(I: PEEInst): Boolean;
    function OpDIV(I: PEEInst): Boolean;
    function OpDIVU(I: PEEInst): Boolean;
    function OpADD(I: PEEInst): Boolean;
    function OpADDU(I: PEEInst): Boolean;
    function OpSUB(I: PEEInst): Boolean;
    function OpSUBU(I: PEEInst): Boolean;
    function OpAND(I: PEEInst): Boolean;
    function OpOR(I: PEEInst): Boolean;
    function OpXOR(I: PEEInst): Boolean;
    function OpNOR(I: PEEInst): Boolean;
    function OpSLT(I: PEEInst): Boolean;
    function OpSLTU(I: PEEInst): Boolean;
    function OpDADD(I: PEEInst): Boolean;
    function OpDADDU(I: PEEInst): Boolean;
    function OpDSUB(I: PEEInst): Boolean;
    function OpDSUBU(I: PEEInst): Boolean;
    function OpTrapR(I: PEEInst): Boolean;
    function OpTrapI(I: PEEInst): Boolean;
    function OpMFSA(I: PEEInst): Boolean;
    function OpMTSA(I: PEEInst): Boolean;
    function OpMTSAB(I: PEEInst): Boolean;
    function OpMTSAH(I: PEEInst): Boolean;
    function OpBLTZ(I: PEEInst): Boolean;
    function OpBGEZ(I: PEEInst): Boolean;
    function OpBLTZL(I: PEEInst): Boolean;
    function OpBGEZL(I: PEEInst): Boolean;
    function OpBLTZAL(I: PEEInst): Boolean;
    function OpBGEZAL(I: PEEInst): Boolean;
    function OpBLTZALL(I: PEEInst): Boolean;
    function OpBGEZALL(I: PEEInst): Boolean;
    function OpJ(I: PEEInst): Boolean;
    function OpJAL(I: PEEInst): Boolean;
    function OpBEQ(I: PEEInst): Boolean;
    function OpBNE(I: PEEInst): Boolean;
    function OpBLEZ(I: PEEInst): Boolean;
    function OpBGTZ(I: PEEInst): Boolean;
    function OpBEQL(I: PEEInst): Boolean;
    function OpBNEL(I: PEEInst): Boolean;
    function OpBLEZL(I: PEEInst): Boolean;
    function OpBGTZL(I: PEEInst): Boolean;
    function OpADDI(I: PEEInst): Boolean;
    function OpADDIU(I: PEEInst): Boolean;
    function OpSLTI(I: PEEInst): Boolean;
    function OpSLTIU(I: PEEInst): Boolean;
    function OpANDI(I: PEEInst): Boolean;
    function OpORI(I: PEEInst): Boolean;
    function OpXORI(I: PEEInst): Boolean;
    function OpLUI(I: PEEInst): Boolean;
    function OpDADDI(I: PEEInst): Boolean;
    function OpDADDIU(I: PEEInst): Boolean;
    function OpLB(I: PEEInst): Boolean;
    function OpLBU(I: PEEInst): Boolean;
    function OpLH(I: PEEInst): Boolean;
    function OpLHU(I: PEEInst): Boolean;
    function OpLW(I: PEEInst): Boolean;
    function OpLWU(I: PEEInst): Boolean;
    function OpLD(I: PEEInst): Boolean;
    function OpLQ(I: PEEInst): Boolean;
    function OpLWL(I: PEEInst): Boolean;
    function OpLWR(I: PEEInst): Boolean;
    function OpLDL(I: PEEInst): Boolean;
    function OpLDR(I: PEEInst): Boolean;
    function OpSB(I: PEEInst): Boolean;
    function OpSH(I: PEEInst): Boolean;
    function OpSW(I: PEEInst): Boolean;
    function OpSD(I: PEEInst): Boolean;
    function OpSQ(I: PEEInst): Boolean;
    function OpSWL(I: PEEInst): Boolean;
    function OpSWR(I: PEEInst): Boolean;
    function OpSDL(I: PEEInst): Boolean;
    function OpSDR(I: PEEInst): Boolean;
    function OpLWC1(I: PEEInst): Boolean;
    function OpSWC1(I: PEEInst): Boolean;
    function OpLQC2(I: PEEInst): Boolean;
    function OpSQC2(I: PEEInst): Boolean;
    function OpCOP0(I: PEEInst): Boolean;
    function OpERET(I: PEEInst): Boolean;
    function OpEI(I: PEEInst): Boolean;
    function OpDI(I: PEEInst): Boolean;
    function OpBC0(I: PEEInst): Boolean;
    function OpMFC1(I: PEEInst): Boolean;
    function OpMTC1(I: PEEInst): Boolean;
    function OpCFC1(I: PEEInst): Boolean;
    function OpCTC1(I: PEEInst): Boolean;
    function OpBC1(I: PEEInst): Boolean;
    function OpFPU(I: PEEInst): Boolean;
    function OpFADD(I: PEEInst): Boolean;
    function OpFMUL(I: PEEInst): Boolean;
    function OpFMOV(I: PEEInst): Boolean;
    function OpCOP2(I: PEEInst): Boolean;
    function OpMMI(I: PEEInst): Boolean;
    function OpMMI0(I: PEEInst): Boolean;
    function OpMMI1(I: PEEInst): Boolean;
    function OpMMI2(I: PEEInst): Boolean;
    function OpMMI3(I: PEEInst): Boolean;
    function OpMMIKernel(I: PEEInst): Boolean;
    function OpTrapHLE(I: PEEInst): Boolean;
  public
    S: TEEState;
    // Advanced by executed instructions; the run loop stops at Deadline^.
    Now, Deadline: PInt64;
    // The last Run returned for an exit request (RequestExit), not at its
    // deadline.
    ExitTaken: Boolean;
    InstructionsExecuted: Int64;
    // Let blocks that only spin (see TEEBlock.Spin) jump to the deadline
    // (BIOS boot: the kernel's idle thread), and the cycles that saved.
    SkipSpins: Boolean;
    SpinCycles: Int64;
    // Diagnostics: the cycles polling blocks were passed over in (exactly as
    // their turns would have run, see FindPoll).
    PollCycles: Int64;
    // Turns of counting-down loops are passed over (SkipCountdown), and the
    // cycles that took.
    SkipCountdowns: Boolean;
    CountdownCycles: Int64;
    // Diagnostics (BIOS boot): SYSCALLs taken to the guest kernel, interrupts
    // taken by line state (index: INT1 * 2 + INT0).
    SyscallLog: TStrings;
    InterruptsTaken: array[0..3] of Int64;
    // SifGetReg calls are logged from this cycle on.
    SyscallLogPolledFrom: Int64;
    // Diagnostics (not serialized): the instruction of the last MMIO access.
    SlowPC: Cardinal;
    ExceptionCount: Int64;
    LastExceptionPC, LastExceptionCode: Cardinal;
    ExceptionCodes: array[0..31] of Int64;
    // The last block starts (diagnostics).
    PCHistory: array[0..15] of Cardinal;
    PCHistoryPos: Integer;
    // Diagnostics: a RAM word checked at every block start; changes go to WatchLog.
    WatchPtr: PCardinal;
    WatchLast: Cardinal;
    WatchLog: TStrings;
    // Diagnostics: block starts by PC when assigned.
    BlockProfile: TDictionary<Cardinal, Int64>;
    // Runs of a block before its code is made (UseJit; tests: 1).
    JitHeat: Integer;
    constructor Create(Bus: TEEBus; Cop2: TEECop2; NowCounter, DeadlineCounter: PInt64);
    destructor Destroy; override;
    procedure Reset;
    // Runs blocks until Deadline^ (or an exit request) with the guest
    // floating-point mode set on this thread.
    procedure Run;
    procedure RequestExit; inline;
    // INTC (INT0, IP2) and DMAC (INT1, IP3) interrupt lines.
    procedure SetInt0(Active: Boolean);
    procedure SetInt1(Active: Boolean);
    function Int0: Boolean; inline;
    // Holds interrupts off whatever Status says (the HLE kernel while it
    // runs interrupt handlers, which may set EIE or rewrite Status).
    procedure SetIntBlock(Value: Boolean);
    // COP0 timer: the absolute cycle where Count reaches Compare next.
    function CompareDue: Int64;
    procedure CompareReached;
    // Takes an exception from outside an instruction (HLE kernel): EPC = PC.
    procedure EnterException(Code: Cardinal);
    procedure SetPC(Value: Cardinal);
    // TLB contents changed outside TLBWI/TLBWR (state load, HLE kernel).
    procedure RebuildMaps;
    procedure WriteTLB(Index: Integer; const E: TEETLBEntry);
    // Code at physical pages changed outside the CPU's direct stores.
    procedure InvalidateBlocks;
    // Guest memory access for the HLE kernel and loaders (no exceptions:
    // False when not mapped).
    function ReadVirtual(Address: Cardinal; Size: Integer; out Value: UInt64): Boolean;
    function WriteVirtual(Address: Cardinal; Size: Integer; Value: UInt64): Boolean;
    function HostPointer(Address: Cardinal): PByte;
    procedure SerializeState(State: TStateArchive);
    property OnSyscall: TEESyscallHook read FOnSyscall write FOnSyscall;
    property OnTrap: TEETrapHook read FOnTrap write FOnTrap;
    property OnDeadline: TEEDeadlineHook read FOnDeadline write FOnDeadline;
    property Cop2: TEECop2 read FCop2;
    property Scratchpad: PByte read FScratch;
    property BlocksBuilt: Int64 read FBlocksBuilt;
    // Experimental: blocks run as generated code where HW.JIT has a backend.
    property UseJit: Boolean read FUseJit write FUseJit;
    property JitBlocks: Int64 read FJitBlocks;
    property JitCompiles: Int64 read FJitCompiles;
    property JitResets: Int64 read FJitResets;
    // Common multimedia operations run as whole-register kernels where the
    // host has them (the default; tests compare with the general handlers).
    // Takes effect for blocks decoded afterwards (InvalidateBlocks).
    property MMIKernels: Boolean read FMMIKernels write FMMIKernels;
    property Count: Cardinal read GetCount;
  end;

// Guest float helpers shared with VU code: inputs with exponent 0 read as
// signed zero and with exponent 255 as the largest finite value.
function EEFloatIn(V: Cardinal): Double; inline;

function PS2FloatAdd(A, B: Cardinal; out Flags: Cardinal): Cardinal;
// A quotient or square root of PS2 floats, rounded to nearest; overflow gives
// the largest value, underflow a signed zero.

function PS2FloatNearest(D: Double): Cardinal;
// Orders PS2 floats like the MAX/MIN instructions do.

function PS2FloatKey(V: Cardinal): Integer; inline;

// The bit the FPU's and the VUs' multiplier loses (the VU manuals: 1 * X may
// differ from X, X * 1 not). Hardware results (ps2autotests' cpu/ee_fpu muldiv,
// fobes.dev's list of 1 * X for X = 0.5 .. 249.5, PCSX2 issue 10519) all fit
// a radix-4 Booth multiplier that drops the low columns of its partial
// products: a negative digit of the multiplier B in its eight lowest places
// (bits 0..15 of B's mantissa) loses what reaches the product's low bits.
// Where the multiplicand A (fs) is a power of two that is all the product
// misses: A * B, both nonzero, in range (exponent 1..255), with such a digit
// is one unit less than the truncated product. With other multiplicands the
// loss also depends on how the partial products sum, which the data do not
// show: those products stay truncated. PS2MulLostBit False: always truncated.
var
  PS2MulLostBit: Boolean = True;

function PS2MulLosesBit(A, B: Cardinal): Boolean; inline;

// The kernel of MMI instruction Op (opcode $1C) where the host has one (nil:
// the general handler runs it).
function EEMMIKernel(Op: Cardinal): TEEMMIKernel;

implementation

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
uses
  HW.HostFPU, PS2.VU.Float;
{$ENDIF}

// PS2 floats have no infinity or NaN: exponent 255 is an ordinary binade
// (the largest value is 7FFFFFFFh) and exponent 0 is zero. A double holds
// every such value exactly.
function EEFloatIn(V: Cardinal): Double;
var
  B: UInt64;
begin
  var E := (V shr 23) and $FF;
  if E = 0 then
    B := UInt64(V and $80000000) shl 32
  else
    B := (UInt64(V and $80000000) shl 32) or (UInt64(E + (1023 - 127)) shl 52) or (UInt64(V and $7FFFFF) shl 29);
  Result := PDouble(@B)^;
end;

function PS2MulLosesBit(A, B: Cardinal): Boolean;
begin
  Result := False;
  if not PS2MulLostBit or ((A and $7FFFFF) <> 0) then
    Exit;
  var EA := Integer((A shr 23) and $FF);
  var EB := Integer((B shr 23) and $FF);
  if (EA = 0) or (EB = 0) or (EA + EB - 127 < 1) or (EA + EB - 127 > 255) then
    Exit;
  // Digit I (bits 2I+1, 2I, 2I-1) is negative where bit 2I+1 is set and not
  // both bits below it.
  var X := B and $FFFF;
  Result := (X and not ((X and (X shl 1)) shl 1) and $AAAA) <> 0;
end;

// The FPU/VU adder aligns the smaller operand with a single guard bit and
// drops whatever is shifted out before adding; the sum is then truncated.
// Flags: 1 overflow, 2 underflow.
function PS2FloatAdd(A, B: Cardinal; out Flags: Cardinal): Cardinal;
begin
  Flags := 0;
  var EA := Integer((A shr 23) and $FF);
  var EB := Integer((B shr 23) and $FF);
  if EA = 0 then
  begin
    if EB = 0 then
      Exit(A and B and $80000000);
    Exit(B);
  end;
  if EB = 0 then
    Exit(A);
  if (B and $7FFFFFFF) > (A and $7FFFFFFF) then
  begin
    var T := A;
    A := B;
    B := T;
    var TE := EA;
    EA := EB;
    EB := TE;
  end;
  var Sign := A and $80000000;
  var MA := ((A and $7FFFFF) or $800000) shl 3;
  var MB := ((B and $7FFFFF) or $800000) shl 3;
  var Align := EA - EB;
  if Align > 0 then
  begin
    if Align < 32 then
      MB := (MB shr Align) and not Cardinal(3)
    else
      MB := 0;
  end;
  if ((A xor B) and $80000000) <> 0 then
  begin
    MA := MA - MB;
    if MA = 0 then
      Exit(0);
    while MA < ($800000 shl 3) do
    begin
      MA := MA shl 1;
      Dec(EA);
    end;
  end
  else
  begin
    MA := MA + MB;
    if (MA and ($800000 shl 4)) <> 0 then
    begin
      MA := MA shr 1;
      Inc(EA);
    end;
  end;
  if EA > 255 then
  begin
    Flags := 1;
    Exit(Sign or $7FFFFFFF);
  end;
  if EA <= 0 then
  begin
    Flags := 2;
    Exit(Sign);
  end;
  Result := Sign or (Cardinal(EA) shl 23) or ((MA shr 3) and $7FFFFF);
end;

function Sar32(V: Cardinal; N: Integer): Cardinal; inline;
begin
  Result := V shr N;
  if Integer(V) < 0 then
    Result := Result or not (Cardinal($FFFFFFFF) shr N);
end;

function Sar64(V: UInt64; N: Integer): UInt64; inline;
begin
  Result := V shr N;
  if Int64(V) < 0 then
    Result := Result or not (UInt64($FFFFFFFFFFFFFFFF) shr N);
end;

{ TEEBus }

function TEEBus.IsEERAM(Address: PByte; Size: NativeUInt): Boolean;
begin
  Result := False;
end;

procedure TEEBus.Read128(Address: Cardinal; out Value: TPS2Reg128);
begin
  Value.Lo := Read(Address, 8);
  Value.Hi := Read(Address + 8, 8);
end;

procedure TEEBus.Write128(Address: Cardinal; const Value: TPS2Reg128);
begin
  Write(Address, Value.Lo, 8);
  Write(Address + 8, Value.Hi, 8);
end;

function TEEBus.CPCond0: Boolean;
begin
  Result := False;
end;

{ TEECop2 }

constructor TEECop2.Create;
begin
  inherited Create;
  Reset;
end;

procedure TEECop2.Reset;
begin
  FillChar(VF, SizeOf(VF), 0);
  FillChar(VI, SizeOf(VI), 0);
  VF[0].UW[3] := $3F800000;
end;

function TEECop2.ReadControl(Index: Integer): Cardinal;
begin
  Result := VI[Index and 31];
end;

procedure TEECop2.WriteControl(Index: Integer; Value: Cardinal);
begin
  if (Index and 31) <> 0 then
    VI[Index and 31] := Value;
end;

function TEECop2.Execute(Op: Cardinal): Boolean;
begin
  Result := False;
end;

procedure TEECop2.Interlock;
begin
end;

procedure TEECop2.Sync;
begin
end;

function TEECop2.Condition: Boolean;
begin
  Result := False;
end;

procedure TEECop2.SerializeState(State: TStateArchive);
begin
  State.Field(VF, SizeOf(VF));
  State.Field(VI, SizeOf(VI));
end;

procedure TEECop2.RunStarts;
begin
end;

procedure TEECop2.RunEnds;
begin
end;

function TEECop2.MacroBatchRoutine(const Ops: array of Cardinal; out Count: Integer; out Target: Pointer; out Running: PBoolean): Pointer;
begin
  Count := 0;
  Target := nil;
  Running := nil;
  Result := nil;
end;

function TEECop2.EmitIdleMacro(J: TJitAsm; Op: Cardinal; Arithmetic: Boolean; Slow: TJitLabel): Boolean;
begin
  Result := False;
end;

function TEECop2.MacroRoutine(Op: Cardinal; out Target: Pointer; out Running: PBoolean): Pointer;
begin
  Target := nil;
  Running := nil;
  Result := nil;
end;

function TEECop2.SyncVFPair: Boolean;
begin
  Sync;
  Result := False;
end;

function TEECop2.BeginVFTransfers: Boolean;
begin
  Result := False;
end;

procedure TEECop2.EndVFTransfers(Written, Last: Cardinal; Count: Integer);
begin
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
function TEECop2.VFTransferShadow: PPS2Reg128;
begin
  Result := nil;
end;

procedure TEECop2.EmitVFChanges(J: TJitAsm; Count: Integer; Last: Cardinal);
begin
end;
{$ENDIF}

function TEECop2.RunningFlag: PBoolean;
begin
  Result := nil;
end;

{ TEECPU }

{ Multimedia kernels }

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
// Each does what the general handler (OpMMI0..3, OpMMI's shifts) does for
// its operation, on whole registers with SSE2: A in RCX, B in RDX, R in R8,
// Sa in R9 (both read before R is written: R may be A or B).

procedure MMIPADDW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        paddd   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSUBW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        psubd   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPCGTW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pcmpgtd xmm0, xmm1
        movdqu  [r8], xmm0
end;

// A where A > B, else B.
procedure MMIPMAXW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        movdqa  xmm2, xmm0
        pcmpgtd xmm2, xmm1
        pand    xmm0, xmm2
        pandn   xmm2, xmm1
        por     xmm0, xmm2
        movdqu  [r8], xmm0
end;

procedure MMIPADDH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        paddw   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSUBH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        psubw   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPCGTH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pcmpgtw xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPMAXH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pmaxsw  xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPADDB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        paddb   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSUBB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        psubb   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPCGTB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pcmpgtb xmm0, xmm1
        movdqu  [r8], xmm0
end;

// B's words 0, 1 interleaved with A's.
procedure MMIPEXTLW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        punpckldq xmm0, xmm1
        movdqu  [r8], xmm0
end;

// B's words 0, 2 then A's.
procedure MMIPPACW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        pshufd  xmm0, xmm0, $08
        pshufd  xmm1, xmm1, $08
        punpcklqdq xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPADDSH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        paddsw  xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSUBSH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        psubsw  xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPEXTLH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        punpcklwd xmm0, xmm1
        movdqu  [r8], xmm0
end;

// B's even halfwords then A's: sign-extended words packed back without
// saturation.
procedure MMIPPACH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        pslld   xmm0, 16
        psrad   xmm0, 16
        pslld   xmm1, 16
        psrad   xmm1, 16
        packssdw xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPADDSB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        paddsb  xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSUBSB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        psubsb  xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPEXTLB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        punpcklbw xmm0, xmm1
        movdqu  [r8], xmm0
end;

// B's even bytes then A's: zero-extended halfwords packed back without
// saturation.
procedure MMIPPACB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        pcmpeqw xmm2, xmm2
        psrlw   xmm2, 8
        pand    xmm0, xmm2
        pand    xmm1, xmm2
        packuswb xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPCEQW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pcmpeqd xmm0, xmm1
        movdqu  [r8], xmm0
end;

// A where A < B, else B.
procedure MMIPMINW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        movdqa  xmm2, xmm1
        pcmpgtd xmm2, xmm0
        pand    xmm0, xmm2
        pandn   xmm2, xmm1
        por     xmm0, xmm2
        movdqu  [r8], xmm0
end;

procedure MMIPCEQH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pcmpeqw xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPMINH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pminsw  xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPCEQB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pcmpeqb xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPEXTUW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        punpckhdq xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPADDUH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        paddusw xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSUBUH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        psubusw xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPEXTUH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        punpckhwd xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPADDUB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        paddusb xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSUBUB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        psubusb xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPEXTUB(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        punpckhbw xmm0, xmm1
        movdqu  [r8], xmm0
end;

// B's low doubleword then A's.
procedure MMIPCPYLD(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        movdqu  xmm1, [rcx]
        punpcklqdq xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPAND(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pand    xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPXOR(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pxor    xmm0, xmm1
        movdqu  [r8], xmm0
end;

// A's high doubleword then B's.
procedure MMIPCPYUD(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        punpckhqdq xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPOR(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        por     xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPNOR(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        por     xmm0, xmm1
        pcmpeqd xmm2, xmm2
        pxor    xmm0, xmm2
        movdqu  [r8], xmm0
end;

// Shifts of B by Sa (halfwords: its low four bits).
procedure MMIPSLLH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        AND     r9d, 15
        movd    xmm1, r9d
        psllw   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSRLH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        AND     r9d, 15
        movd    xmm1, r9d
        psrlw   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSRAH(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        AND     r9d, 15
        movd    xmm1, r9d
        psraw   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSLLW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        AND     r9d, 31
        movd    xmm1, r9d
        pslld   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSRLW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        AND     r9d, 31
        movd    xmm1, r9d
        psrld   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure MMIPSRAW(A, B, R: PPS2Reg128; Sa: NativeUInt);
asm
        .       NOFRAME
        movdqu  xmm0, [rdx]
        AND     r9d, 31
        movd    xmm1, r9d
        psrad   xmm0, xmm1
        movdqu  [r8], xmm0
end;

type
  TEEMMIKernelEntry = record
    Funct, Sa: Byte;
    Kernel: TEEMMIKernel;
  end;

const
  // (Sa 255: the shifts, Sa their amount.)
  EEMMIKernels: array[0..44] of TEEMMIKernelEntry = (
    (Funct: $08; Sa: 0; Kernel: MMIPADDW), (Funct: $08; Sa: 1; Kernel: MMIPSUBW),
    (Funct: $08; Sa: 2; Kernel: MMIPCGTW), (Funct: $08; Sa: 3; Kernel: MMIPMAXW),
    (Funct: $08; Sa: 4; Kernel: MMIPADDH), (Funct: $08; Sa: 5; Kernel: MMIPSUBH),
    (Funct: $08; Sa: 6; Kernel: MMIPCGTH), (Funct: $08; Sa: 7; Kernel: MMIPMAXH),
    (Funct: $08; Sa: 8; Kernel: MMIPADDB), (Funct: $08; Sa: 9; Kernel: MMIPSUBB),
    (Funct: $08; Sa: 10; Kernel: MMIPCGTB), (Funct: $08; Sa: 18; Kernel: MMIPEXTLW),
    (Funct: $08; Sa: 19; Kernel: MMIPPACW), (Funct: $08; Sa: 20; Kernel: MMIPADDSH),
    (Funct: $08; Sa: 21; Kernel: MMIPSUBSH), (Funct: $08; Sa: 22; Kernel: MMIPEXTLH),
    (Funct: $08; Sa: 23; Kernel: MMIPPACH), (Funct: $08; Sa: 24; Kernel: MMIPADDSB),
    (Funct: $08; Sa: 25; Kernel: MMIPSUBSB), (Funct: $08; Sa: 26; Kernel: MMIPEXTLB),
    (Funct: $08; Sa: 27; Kernel: MMIPPACB),
    (Funct: $28; Sa: 2; Kernel: MMIPCEQW), (Funct: $28; Sa: 3; Kernel: MMIPMINW),
    (Funct: $28; Sa: 6; Kernel: MMIPCEQH), (Funct: $28; Sa: 7; Kernel: MMIPMINH),
    (Funct: $28; Sa: 10; Kernel: MMIPCEQB), (Funct: $28; Sa: 18; Kernel: MMIPEXTUW),
    (Funct: $28; Sa: 20; Kernel: MMIPADDUH), (Funct: $28; Sa: 21; Kernel: MMIPSUBUH),
    (Funct: $28; Sa: 22; Kernel: MMIPEXTUH), (Funct: $28; Sa: 24; Kernel: MMIPADDUB),
    (Funct: $28; Sa: 25; Kernel: MMIPSUBUB), (Funct: $28; Sa: 26; Kernel: MMIPEXTUB),
    (Funct: $09; Sa: 14; Kernel: MMIPCPYLD), (Funct: $09; Sa: 18; Kernel: MMIPAND),
    (Funct: $09; Sa: 19; Kernel: MMIPXOR),
    (Funct: $29; Sa: 14; Kernel: MMIPCPYUD), (Funct: $29; Sa: 18; Kernel: MMIPOR),
    (Funct: $29; Sa: 19; Kernel: MMIPNOR),
    (Funct: $34; Sa: 255; Kernel: MMIPSLLH), (Funct: $36; Sa: 255; Kernel: MMIPSRLH),
    (Funct: $37; Sa: 255; Kernel: MMIPSRAH), (Funct: $3C; Sa: 255; Kernel: MMIPSLLW),
    (Funct: $3E; Sa: 255; Kernel: MMIPSRLW), (Funct: $3F; Sa: 255; Kernel: MMIPSRAW));

function EEMMIKernelIndex(Op: Cardinal): Integer;
begin
  var Funct := Op and $3F;
  var Sa := (Op shr 6) and 31;
  for var K := 0 to High(EEMMIKernels) do
    if (EEMMIKernels[K].Funct = Funct) and ((EEMMIKernels[K].Sa = Sa) or (EEMMIKernels[K].Sa = 255)) then
      Exit(K);
  Result := -1;
end;
{$ELSE}

type
  TEEMMIKernelEntry = record
    Funct, Sa: Byte;
    Kernel: TEEMMIKernel;
  end;

var
  EEMMIKernels: array[0..0] of TEEMMIKernelEntry;

function EEMMIKernelIndex(Op: Cardinal): Integer;
begin
  Result := -1;
end;
{$ENDIF}

function EEMMIKernel(Op: Cardinal): TEEMMIKernel;
begin
  var K := EEMMIKernelIndex(Op);
  if K < 0 then
    Exit(nil);
  Result := EEMMIKernels[K].Kernel;
end;

constructor TEECPU.Create(Bus: TEEBus; Cop2: TEECop2; NowCounter, DeadlineCounter: PInt64);
begin
  inherited Create;
  if (Bus = nil) or (Cop2 = nil) or (NowCounter = nil) or (DeadlineCounter = nil) then
    raise EArgumentException.Create('EE CPU requires a bus, COP2 and time counters');
  FBus := Bus;
  FCop2 := Cop2;
  Now := NowCounter;
  Deadline := DeadlineCounter;
  FScratch := AllocMem(PS2ScratchpadSize);
  FReadMap := AllocMem(SizeOf(TEEPageMap));
  FWriteMap := AllocMem(SizeOf(TEEPageMap));
  FGenMap := AllocMem(SizeOf(TEEGenMap));
  FPhys := AllocMem(SizeOf(TEEPhysMap));
  JitHeat := 2;
  FMMIKernels := True;
  Reset;
end;

destructor TEECPU.Destroy;
begin
  FJitCarriedPages.Free;
  FJit.Free;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  FJitFloatPlans.Free;
  FJitMappedPlans.Free;
{$ENDIF}
  FreeMem(FScratch);
  FreeMem(FReadMap);
  FreeMem(FWriteMap);
  FreeMem(FGenMap);
  FreeMem(FPhys);
  inherited;
end;

procedure TEECPU.Reset;
begin
  S := Default(TEEState);
  S.PC := $BFC00000;
  S.COP0[C0Status] := EESRERL or EESRBEV;
  S.COP0[C0PRId] := $00002E20;
  S.COP0[C0Config] := $00000440;
  S.COP0[C0Random] := 47;
  S.FCR31 := $01000001;
  S.CountBase := Now^;
  S.PerfBase := Now^;
  FillChar(FScratch^, PS2ScratchpadSize, 0);
  FInt0 := False;
  FInt1 := False;
  FIntBlock := False;
  FExitRequest := False;
  FCop2.Reset;
  RebuildMaps;
  UpdateInterrupts;
end;

procedure TEECPU.RequestExit;
begin
  FExitRequest := True;
end;

procedure TEECPU.UpdateInterrupts;
begin
  var SR := S.COP0[C0Status];
  var Cause := S.COP0[C0Cause] and not Cardinal(EECauseIP2 or EECauseIP3);
  if FInt0 then
    Cause := Cause or EECauseIP2;
  if FInt1 then
    Cause := Cause or EECauseIP3;
  S.COP0[C0Cause] := Cause;
  var Was := FIntPending;
  FIntPending := not FIntBlock and ((SR and (EESRIE or EESREIE or EESREXL or EESRERL)) = (EESRIE or EESREIE)) and
    ((Cause and SR and $8C00) <> 0);
  if FIntPending and not Was then
    FIntDelay := True;
  if FIntPending then
    FExitRequest := True;
end;

procedure TEECPU.SetIntBlock(Value: Boolean);
begin
  if FIntBlock <> Value then
  begin
    FIntBlock := Value;
    UpdateInterrupts;
  end;
end;

procedure TEECPU.SetInt0(Active: Boolean);
begin
  if FInt0 <> Active then
  begin
    FInt0 := Active;
    UpdateInterrupts;
  end;
end;

function TEECPU.Int0: Boolean;
begin
  Result := FInt0;
end;

procedure TEECPU.SetInt1(Active: Boolean);
begin
  if FInt1 <> Active then
  begin
    FInt1 := Active;
    UpdateInterrupts;
  end;
end;

function TEECPU.GetCount: Cardinal;
begin
  Result := Cardinal(UInt64(Now^ - S.CountBase));
end;

function TEECPU.CompareDue: Int64;
begin
  var Distance := Int64(Cardinal(S.COP0[C0Compare] - GetCount));
  if Distance = 0 then
    Distance := $100000000;
  Result := Now^ + Distance;
end;

procedure TEECPU.CompareReached;
begin
  S.COP0[C0Cause] := S.COP0[C0Cause] or EECauseIP7;
  UpdateInterrupts;
end;

procedure TEECPU.SetPC(Value: Cardinal);
begin
  S.PC := Value;
end;

{ Address maps }

procedure TEECPU.MapRange(VBase, Size, Phys: Cardinal; Flags: Cardinal);
begin
  var Pages := Size shr 12;
  for var K := 0 to Integer(Pages) - 1 do
  begin
    var V := (VBase shr 12) + Cardinal(K);
    if V >= EEPageCount then
      Break;
    var P := Phys + Cardinal(K) shl 12;
    FPhys[V] := (P and $FFFFF000) or Flags;
    if (Flags and PhysValid) = 0 then
    begin
      FReadMap[V] := nil;
      FWriteMap[V] := nil;
      FGenMap[V] := @FDummyGen;
      Continue;
    end;
    if (Flags and PhysScratch) <> 0 then
    begin
      var Offset := (Cardinal(K) shl 12) and (PS2ScratchpadSize - 1);
      FReadMap[V] := FScratch + Offset;
      FWriteMap[V] := FScratch + Offset;
      FGenMap[V] := @FScratchGen[Offset shr 12];
      Continue;
    end;
    FReadMap[V] := FBus.PagePointer(P shr 12, False);
    if (Flags and PhysDirty) <> 0 then
      FWriteMap[V] := FBus.PagePointer(P shr 12, True)
    else
      FWriteMap[V] := nil;
    FGenMap[V] := FBus.PageGeneration(P shr 12);
  end;
end;

procedure TEECPU.UnmapRange(VBase, Size: Cardinal);
begin
  for var K := 0 to Integer(Size shr 12) - 1 do
  begin
    var V := (VBase shr 12) + Cardinal(K);
    if V >= EEPageCount then
      Break;
    FPhys[V] := 0;
    FReadMap[V] := nil;
    FWriteMap[V] := nil;
    FGenMap[V] := @FDummyGen;
  end;
end;

procedure TEECPU.EntryRange(const E: TEETLBEntry; out Base, Size: Cardinal);
begin
  var Mask := E.PageMask and $01FFE000;
  Size := (Mask + $2000);
  Base := E.EntryHi and not (Mask or $1FFF);
end;

procedure TEECPU.MapTLBEntry(Index: Integer);
begin
  var E := S.TLB[Index];
  var Base, Size: Cardinal;
  EntryRange(E, Base, Size);
  // Only KUSEG and KSEG3 go through the TLB.
  if (Base >= $80000000) and (Base < $C0000000) then
    Exit;
  if (E.EntryLo0 and $80000000) <> 0 then
  begin
    // Scratchpad: 16 KiB at the even page.
    MapRange(Base, PS2ScratchpadSize, 0, PhysPresent or PhysValid or PhysDirty or PhysScratch);
    Exit;
  end;
  var Half := Size shr 1;
  for var Part := 0 to 1 do
  begin
    var Lo := E.EntryLo0;
    if Part = 1 then
      Lo := E.EntryLo1;
    var Flags: Cardinal := PhysPresent;
    if (Lo and 2) <> 0 then
      Flags := Flags or PhysValid;
    if (Lo and 4) <> 0 then
      Flags := Flags or PhysDirty;
    var Phys := ((Lo shr 6) and $FFFFF) shl 12;
    MapRange(Base + Cardinal(Part) * Half, Half, Phys and not (Half - 1), Flags);
  end;
end;

procedure TEECPU.RebuildTLBRange(Base, Size: Cardinal);
begin
  if (Base >= $80000000) and (Base < $C0000000) then
    Exit;
  UnmapRange(Base, Size);
  // Entries overlapping the range, the lowest index last (it wins).
  for var K := 47 downto 0 do
  begin
    var B, Z: Cardinal;
    EntryRange(S.TLB[K], B, Z);
    if (UInt64(B) < UInt64(Base) + Size) and (UInt64(Base) < UInt64(B) + Z) and
      (((S.TLB[K].EntryLo0 or S.TLB[K].EntryLo1) and 2) <> 0) then
      MapTLBEntry(K);
  end;
end;

procedure TEECPU.RebuildMaps;
begin
  for var V := 0 to EEPageCount - 1 do
  begin
    FPhys[V] := 0;
    FReadMap[V] := nil;
    FWriteMap[V] := nil;
    FGenMap[V] := @FDummyGen;
  end;
  // KSEG0 and KSEG1: physical = virtual and $1FFFFFFF.
  MapRange($80000000, $20000000, 0, PhysPresent or PhysValid or PhysDirty);
  MapRange($A0000000, $20000000, 0, PhysPresent or PhysValid or PhysDirty);
  for var K := 47 downto 0 do
    if ((S.TLB[K].EntryLo0 or S.TLB[K].EntryLo1) and 2) <> 0 then
      MapTLBEntry(K);
  ClearBlocks;
end;

procedure TEECPU.WriteTLB(Index: Integer; const E: TEETLBEntry);
begin
  var OldBase, OldSize, NewBase, NewSize: Cardinal;
  EntryRange(S.TLB[Index], OldBase, OldSize);
  S.TLB[Index] := E;
  S.TLB[Index].PageMask := E.PageMask and $01FFE000;
  S.TLB[Index].EntryHi := E.EntryHi and $FFFFE0FF;
  S.TLB[Index].EntryLo0 := E.EntryLo0 and $8FFFFFFF;
  S.TLB[Index].EntryLo1 := E.EntryLo1 and $0FFFFFFF;
  EntryRange(S.TLB[Index], NewBase, NewSize);
  RebuildTLBRange(OldBase, OldSize);
  RebuildTLBRange(NewBase, NewSize);
  ClearBlocks;
end;

function TEECPU.HostPointer(Address: Cardinal): PByte;
begin
  Result := FReadMap[Address shr 12];
  if Result <> nil then
    Inc(Result, Address and $FFF);
end;

function TEECPU.ReadVirtual(Address: Cardinal; Size: Integer; out Value: UInt64): Boolean;
begin
  Value := 0;
  var P := FReadMap[Address shr 12];
  if (P <> nil) and (((Address and $FFF) + Cardinal(Size)) <= $1000) then
  begin
    Inc(P, Address and $FFF);
    case Size of
      1:
        Value := P^;
      2:
        Value := PWord(P)^;
      4:
        Value := PCardinal(P)^;
    else
      Value := PUInt64(P)^;
    end;
    Exit(True);
  end;
  var E := FPhys[Address shr 12];
  if (E and PhysValid) = 0 then
    Exit(False);
  Value := FBus.Read((E and $FFFFF000) or (Address and $FFF), Size);
  Result := True;
end;

function TEECPU.WriteVirtual(Address: Cardinal; Size: Integer; Value: UInt64): Boolean;
begin
  var P := FWriteMap[Address shr 12];
  if (P <> nil) and (((Address and $FFF) + Cardinal(Size)) <= $1000) then
  begin
    Inc(P, Address and $FFF);
    case Size of
      1:
        P^ := Byte(Value);
      2:
        PWord(P)^ := Word(Value);
      4:
        PCardinal(P)^ := Cardinal(Value);
    else
      PUInt64(P)^ := Value;
    end;
    Inc(FGenMap[Address shr 12]^);
    Exit(True);
  end;
  var E := FPhys[Address shr 12];
  if (E and PhysValid) = 0 then
    Exit(False);
  FBus.Write((E and $FFFFF000) or (Address and $FFF), Value, Size);
  Result := True;
end;

{ Exceptions }

function TEECPU.Raise_(I: PEEInst; Code: Cardinal): Boolean;
begin
  var PC := I.Addr;
  var InSlot := (I.Flags and IFSlot) <> 0;
  var Cause := S.COP0[C0Cause] and not Cardinal($8000007C);
  Cause := Cause or (Code shl 2);
  var SR := S.COP0[C0Status];
  var Vector: Cardinal := $80000180;
  if Code = EEExcInterrupt then
    Vector := $80000200;
  if (SR and EESREXL) = 0 then
  begin
    if InSlot then
    begin
      S.COP0[C0EPC] := PC - 4;
      Cause := Cause or EECauseBD;
    end
    else
      S.COP0[C0EPC] := PC;
    if ((Code = EEExcTLBL) or (Code = EEExcTLBS)) and ((FPhys[S.COP0[C0BadVAddr] shr 12] and PhysPresent) = 0) then
      Vector := $80000000;
  end;
  if (SR and EESRBEV) <> 0 then
    Vector := Vector - $80000000 + $BFC00200;
  S.COP0[C0Cause] := Cause;
  S.COP0[C0Status] := SR or EESREXL;
  S.PC := Vector;
  Inc(ExceptionCount);
  Inc(ExceptionCodes[Code and 31]);
  LastExceptionPC := PC;
  LastExceptionCode := Code;
  UpdateInterrupts;
  FStop := StopPC;
  Result := True;
end;

procedure TEECPU.EnterException(Code: Cardinal);
begin
  FSingle[0] := Default(TEEInst);
  FSingle[0].Addr := S.PC;
  Raise_(@FSingle[0], Code);
  FStop := 0;
end;

function TEECPU.AddressFault(I: PEEInst; Address, Code: Cardinal): Boolean;
begin
  S.COP0[C0BadVAddr] := Address;
  if (Code = EEExcTLBL) or (Code = EEExcTLBS) or (Code = EEExcMod) then
  begin
    S.COP0[C0EntryHi] := (Address and $FFFFE000) or (S.COP0[C0EntryHi] and $FF);
    S.COP0[C0Context] := (S.COP0[C0Context] and $FF800000) or ((Address shr 9) and $007FFFF0);
  end;
  Result := Raise_(I, Code);
end;

procedure TEECPU.FetchFault(PC: Cardinal);
begin
  FSingle[0] := Default(TEEInst);
  FSingle[0].Addr := PC;
  var Code: Cardinal := EEExcTLBL;
  if (PC and 3) <> 0 then
    Code := EEExcAdEL;
  AddressFault(@FSingle[0], PC, Code);
  FStop := 0;
end;

function TEECPU.Translate(I: PEEInst; A: Cardinal; Writing: Boolean; out Phys: Cardinal): Boolean;
begin
  var E := FPhys[A shr 12];
  if (E and PhysValid) = 0 then
  begin
    if Writing then
      Exit(AddressFault(I, A, EEExcTLBS))
    else
      Exit(AddressFault(I, A, EEExcTLBL));
  end;
  if Writing and ((E and PhysDirty) = 0) then
    Exit(AddressFault(I, A, EEExcMod));
  Phys := (E and $FFFFF000) or (A and $FFF);
  Result := False;
end;

function TEECPU.LoadSlow(I: PEEInst; A: Cardinal; Size: Integer; out V: UInt64): Boolean;
begin
  V := 0;
  if (A and Cardinal(Size - 1)) <> 0 then
    Exit(AddressFault(I, A, EEExcAdEL));
  var P := FReadMap[A shr 12];
  if P <> nil then
  begin
    Inc(P, A and $FFF);
    case Size of
      1:
        V := P^;
      2:
        V := PWord(P)^;
      4:
        V := PCardinal(P)^;
    else
      V := PUInt64(P)^;
    end;
    Exit(False);
  end;
  var Phys: Cardinal;
  if Translate(I, A, False, Phys) then
    Exit(True);
  SlowPC := I.Addr;
  V := FBus.Read(Phys, Size);
  Result := False;
end;

function TEECPU.StoreSlow(I: PEEInst; A: Cardinal; Size: Integer; V: UInt64): Boolean;
begin
  if (A and Cardinal(Size - 1)) <> 0 then
    Exit(AddressFault(I, A, EEExcAdES));
  var P := FWriteMap[A shr 12];
  if P <> nil then
  begin
    Inc(P, A and $FFF);
    case Size of
      1:
        P^ := Byte(V);
      2:
        PWord(P)^ := Word(V);
      4:
        PCardinal(P)^ := Cardinal(V);
    else
      PUInt64(P)^ := V;
    end;
    Inc(FGenMap[A shr 12]^);
    Exit(False);
  end;
  var Phys: Cardinal;
  if Translate(I, A, True, Phys) then
    Exit(True);
  // ROM and other read-only physical pages ignore stores.
  if FReadMap[A shr 12] = nil then
    FBus.Write(Phys, V, Size);
  Result := FExitRequest;
  if Result then
    FStop := StopLeave;
end;

function TEECPU.Load128(I: PEEInst; A: Cardinal; out V: TPS2Reg128): Boolean;
begin
  A := A and not Cardinal(15);
  var P := FReadMap[A shr 12];
  if P <> nil then
  begin
    V := PPS2Reg128(P + (A and $FFF))^;
    Exit(False);
  end;
  var Phys: Cardinal;
  if Translate(I, A, False, Phys) then
  begin
    V := Default(TPS2Reg128);
    Exit(True);
  end;
  FBus.Read128(Phys, V);
  Result := False;
end;

function TEECPU.Store128(I: PEEInst; A: Cardinal; const V: TPS2Reg128): Boolean;
begin
  A := A and not Cardinal(15);
  var P := FWriteMap[A shr 12];
  if P <> nil then
  begin
    PPS2Reg128(P + (A and $FFF))^ := V;
    Inc(FGenMap[A shr 12]^);
    Exit(False);
  end;
  var Phys: Cardinal;
  if Translate(I, A, True, Phys) then
    Exit(True);
  if FReadMap[A shr 12] = nil then
    FBus.Write128(Phys, V);
  Result := FExitRequest;
  if Result then
    FStop := StopLeave;
end;

{ Integer handlers }

function TEECPU.OpNOP(I: PEEInst): Boolean;
begin
  Result := False;
end;

function TEECPU.OpReserved(I: PEEInst): Boolean;
begin
  Result := Raise_(I, EEExcReserved);
end;

function TEECPU.OpFetchFault(I: PEEInst): Boolean;
begin
  Result := AddressFault(I, I.Addr, EEExcTLBL);
end;

function TEECPU.OpSLL(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := SX32(Cardinal(S.GPR[I.T].Lo) shl I.Sa);
  Result := False;
end;

function TEECPU.OpSRL(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := SX32(Cardinal(S.GPR[I.T].Lo) shr I.Sa);
  Result := False;
end;

function TEECPU.OpSRA(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := SX32(Sar32(Cardinal(S.GPR[I.T].Lo), I.Sa));
  Result := False;
end;

function TEECPU.OpSLLV(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := SX32(Cardinal(S.GPR[I.T].Lo) shl (S.GPR[I.S].Lo and 31));
  Result := False;
end;

function TEECPU.OpSRLV(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := SX32(Cardinal(S.GPR[I.T].Lo) shr (S.GPR[I.S].Lo and 31));
  Result := False;
end;

function TEECPU.OpSRAV(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := SX32(Sar32(Cardinal(S.GPR[I.T].Lo), S.GPR[I.S].Lo and 31));
  Result := False;
end;

function TEECPU.OpDSLL(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.GPR[I.T].Lo shl I.Sa;
  Result := False;
end;

function TEECPU.OpDSRL(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.GPR[I.T].Lo shr I.Sa;
  Result := False;
end;

function TEECPU.OpDSRA(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := Sar64(S.GPR[I.T].Lo, I.Sa);
  Result := False;
end;

function TEECPU.OpDSLLV(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.GPR[I.T].Lo shl (S.GPR[I.S].Lo and 63);
  Result := False;
end;

function TEECPU.OpDSRLV(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.GPR[I.T].Lo shr (S.GPR[I.S].Lo and 63);
  Result := False;
end;

function TEECPU.OpDSRAV(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := Sar64(S.GPR[I.T].Lo, S.GPR[I.S].Lo and 63);
  Result := False;
end;

function TEECPU.OpJR(I: PEEInst): Boolean;
begin
  FBranchTarget := Cardinal(S.GPR[I.S].Lo);
  FBranchTaken := True;
  Result := False;
end;

function TEECPU.OpJALR(I: PEEInst): Boolean;
begin
  FBranchTarget := Cardinal(S.GPR[I.S].Lo);
  FBranchTaken := True;
  S.GPR[I.D].Lo := SX32(I.Addr + 8);
  Result := False;
end;

function TEECPU.OpMOVZ(I: PEEInst): Boolean;
begin
  if S.GPR[I.T].Lo = 0 then
    S.GPR[I.D].Lo := S.GPR[I.S].Lo;
  Result := False;
end;

function TEECPU.OpMOVN(I: PEEInst): Boolean;
begin
  if S.GPR[I.T].Lo <> 0 then
    S.GPR[I.D].Lo := S.GPR[I.S].Lo;
  Result := False;
end;

function TEECPU.OpSYSCALL(I: PEEInst): Boolean;
begin
  if not Assigned(FOnSyscall) then
  begin
    // SifGetReg (7Ah) is polled: left out.
    if (SyscallLog <> nil) and (SyscallLog.Count < 200000) and ((S.GPR[3].UW[0] <> $7A) or (Now^ > SyscallLogPolledFrom)) then
      SyscallLog.Add(Format('%d syscall %d a0 %.8x a1 %.8x pc %.8x ra %.8x', [Now^ div 4915200,
            Integer(S.GPR[3].UW[0]), S.GPR[4].UW[0], S.GPR[5].UW[0], I.Addr, S.GPR[31].UW[0]]));
    Exit(Raise_(I, EEExcSyscall));
  end;
  if ((I.Flags and IFSlot) <> 0) and FBranchTaken then
    S.PC := FBranchTarget
  else
    S.PC := I.Addr + 4;
  FOnSyscall(Self);
  // The kernel may have changed Status (thread switch, interrupt return).
  UpdateInterrupts;
  FStop := StopPC;
  Result := True;
end;

function TEECPU.OpTrapHLE(I: PEEInst): Boolean;
begin
  if not Assigned(FOnTrap) then
    Exit(Raise_(I, EEExcReserved));
  S.PC := I.Addr + 4;
  FOnTrap(Self, I.Op and $03FFFFFF);
  UpdateInterrupts;
  FStop := StopPC;
  Result := True;
end;

function TEECPU.OpBREAK(I: PEEInst): Boolean;
begin
  Result := Raise_(I, EEExcBreak);
end;

function TEECPU.OpMFHI(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.HI.Lo;
  Result := False;
end;

function TEECPU.OpMTHI(I: PEEInst): Boolean;
begin
  S.HI.Lo := S.GPR[I.S].Lo;
  Result := False;
end;

function TEECPU.OpMFLO(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.LO.Lo;
  Result := False;
end;

function TEECPU.OpMTLO(I: PEEInst): Boolean;
begin
  S.LO.Lo := S.GPR[I.S].Lo;
  Result := False;
end;

function TEECPU.OpMULT(I: PEEInst): Boolean;
begin
  var P := Int64(Integer(Cardinal(S.GPR[I.S].Lo))) * Int64(Integer(Cardinal(S.GPR[I.T].Lo)));
  S.LO.Lo := SX32(UInt64(P));
  S.HI.Lo := SX32(UInt64(P) shr 32);
  S.GPR[I.D].Lo := S.LO.Lo;
  Result := False;
end;

function TEECPU.OpMULTU(I: PEEInst): Boolean;
begin
  var P := UInt64(Cardinal(S.GPR[I.S].Lo)) * Cardinal(S.GPR[I.T].Lo);
  S.LO.Lo := SX32(P);
  S.HI.Lo := SX32(P shr 32);
  S.GPR[I.D].Lo := S.LO.Lo;
  Result := False;
end;

procedure DivideSigned(N, D: Integer; out Lo, Hi: UInt64); inline;
begin
  if D = 0 then
  begin
    Hi := SX32(Cardinal(N));
    if N < 0 then
      Lo := 1
    else
      Lo := UInt64($FFFFFFFFFFFFFFFF);
  end
  else if (N = Low(Integer)) and (D = -1) then
  begin
    Lo := SX32($80000000);
    Hi := 0;
  end
  else
  begin
    Lo := SX32(Cardinal(N div D));
    Hi := SX32(Cardinal(N mod D));
  end;
end;

procedure DivideUnsigned(N, D: Cardinal; out Lo, Hi: UInt64); inline;
begin
  if D = 0 then
  begin
    Lo := UInt64($FFFFFFFFFFFFFFFF);
    Hi := SX32(N);
  end
  else
  begin
    Lo := SX32(N div D);
    Hi := SX32(N mod D);
  end;
end;

function TEECPU.OpDIV(I: PEEInst): Boolean;
begin
  DivideSigned(Integer(Cardinal(S.GPR[I.S].Lo)), Integer(Cardinal(S.GPR[I.T].Lo)), S.LO.Lo, S.HI.Lo);
  Result := False;
end;

function TEECPU.OpDIVU(I: PEEInst): Boolean;
begin
  DivideUnsigned(Cardinal(S.GPR[I.S].Lo), Cardinal(S.GPR[I.T].Lo), S.LO.Lo, S.HI.Lo);
  Result := False;
end;

function TEECPU.OpADD(I: PEEInst): Boolean;
begin
  var Sum := Int64(Integer(Cardinal(S.GPR[I.S].Lo))) + Int64(Integer(Cardinal(S.GPR[I.T].Lo)));
  if (Sum < Low(Integer)) or (Sum > High(Integer)) then
    Exit(Raise_(I, EEExcOverflow));
  S.GPR[I.D].Lo := UInt64(Sum);
  Result := False;
end;

function TEECPU.OpADDU(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := SX32(Add32(Cardinal(S.GPR[I.S].Lo), Cardinal(S.GPR[I.T].Lo)));
  Result := False;
end;

function TEECPU.OpSUB(I: PEEInst): Boolean;
begin
  var Diff := Int64(Integer(Cardinal(S.GPR[I.S].Lo))) - Int64(Integer(Cardinal(S.GPR[I.T].Lo)));
  if (Diff < Low(Integer)) or (Diff > High(Integer)) then
    Exit(Raise_(I, EEExcOverflow));
  S.GPR[I.D].Lo := UInt64(Diff);
  Result := False;
end;

function TEECPU.OpSUBU(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := SX32(Sub32(Cardinal(S.GPR[I.S].Lo), Cardinal(S.GPR[I.T].Lo)));
  Result := False;
end;

function TEECPU.OpAND(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.GPR[I.S].Lo and S.GPR[I.T].Lo;
  Result := False;
end;

function TEECPU.OpOR(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.GPR[I.S].Lo or S.GPR[I.T].Lo;
  Result := False;
end;

function TEECPU.OpXOR(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.GPR[I.S].Lo xor S.GPR[I.T].Lo;
  Result := False;
end;

function TEECPU.OpNOR(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := not (S.GPR[I.S].Lo or S.GPR[I.T].Lo);
  Result := False;
end;

function TEECPU.OpSLT(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := Ord(Int64(S.GPR[I.S].Lo) < Int64(S.GPR[I.T].Lo));
  Result := False;
end;

function TEECPU.OpSLTU(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := Ord(S.GPR[I.S].Lo < S.GPR[I.T].Lo);
  Result := False;
end;

function TEECPU.OpDADD(I: PEEInst): Boolean;
begin
  var A := S.GPR[I.S].Lo;
  var B := S.GPR[I.T].Lo;
  var R := Add64(A, B);
  if (((A xor R) and (B xor R)) shr 63) <> 0 then
    Exit(Raise_(I, EEExcOverflow));
  S.GPR[I.D].Lo := R;
  Result := False;
end;

function TEECPU.OpDADDU(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := Add64(S.GPR[I.S].Lo, S.GPR[I.T].Lo);
  Result := False;
end;

function TEECPU.OpDSUB(I: PEEInst): Boolean;
begin
  var A := S.GPR[I.S].Lo;
  var B := S.GPR[I.T].Lo;
  var R := Sub64(A, B);
  if (((A xor B) and (A xor R)) shr 63) <> 0 then
    Exit(Raise_(I, EEExcOverflow));
  S.GPR[I.D].Lo := R;
  Result := False;
end;

function TEECPU.OpDSUBU(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := Sub64(S.GPR[I.S].Lo, S.GPR[I.T].Lo);
  Result := False;
end;

function TrapCondition(Kind: Cardinal; A, B: UInt64): Boolean;
begin
  case Kind of
    0:
      Result := Int64(A) >= Int64(B);
    1:
      Result := A >= B;
    2:
      Result := Int64(A) < Int64(B);
    3:
      Result := A < B;
    4:
      Result := A = B;
    6:
      Result := A <> B;
  else
    Result := False;
  end;
end;

function TEECPU.OpTrapR(I: PEEInst): Boolean;
begin
  if TrapCondition(I.Op and 7, S.GPR[I.S].Lo, S.GPR[I.T].Lo) then
    Exit(Raise_(I, EEExcTrap));
  Result := False;
end;

function TEECPU.OpTrapI(I: PEEInst): Boolean;
begin
  if TrapCondition((I.Op shr 16) and 7, S.GPR[I.S].Lo, SX32(I.Imm)) then
    Exit(Raise_(I, EEExcTrap));
  Result := False;
end;

function TEECPU.OpMFSA(I: PEEInst): Boolean;
begin
  S.GPR[I.D].Lo := S.SA;
  Result := False;
end;

function TEECPU.OpMTSA(I: PEEInst): Boolean;
begin
  S.SA := Cardinal(S.GPR[I.S].Lo) and $F;
  Result := False;
end;

function TEECPU.OpMTSAB(I: PEEInst): Boolean;
begin
  S.SA := (Cardinal(S.GPR[I.S].Lo) xor I.Imm) and $F;
  Result := False;
end;

function TEECPU.OpMTSAH(I: PEEInst): Boolean;
begin
  S.SA := ((Cardinal(S.GPR[I.S].Lo) xor I.Imm) and 7) * 2;
  Result := False;
end;

{ Branches: Imm holds the target. }

function TEECPU.OpBLTZ(I: PEEInst): Boolean;
begin
  FBranchTaken := Int64(S.GPR[I.S].Lo) < 0;
  FBranchTarget := I.Imm;
  Result := False;
end;

function TEECPU.OpBGEZ(I: PEEInst): Boolean;
begin
  FBranchTaken := Int64(S.GPR[I.S].Lo) >= 0;
  FBranchTarget := I.Imm;
  Result := False;
end;

function TEECPU.OpBLTZL(I: PEEInst): Boolean;
begin
  if Int64(S.GPR[I.S].Lo) < 0 then
  begin
    FBranchTaken := True;
    FBranchTarget := I.Imm;
    Exit(False);
  end;
  FStop := StopSkip;
  Result := True;
end;

function TEECPU.OpBGEZL(I: PEEInst): Boolean;
begin
  if Int64(S.GPR[I.S].Lo) >= 0 then
  begin
    FBranchTaken := True;
    FBranchTarget := I.Imm;
    Exit(False);
  end;
  FStop := StopSkip;
  Result := True;
end;

function TEECPU.OpBLTZAL(I: PEEInst): Boolean;
begin
  FBranchTaken := Int64(S.GPR[I.S].Lo) < 0;
  FBranchTarget := I.Imm;
  S.GPR[31].Lo := SX32(I.Addr + 8);
  Result := False;
end;

function TEECPU.OpBGEZAL(I: PEEInst): Boolean;
begin
  FBranchTaken := Int64(S.GPR[I.S].Lo) >= 0;
  FBranchTarget := I.Imm;
  S.GPR[31].Lo := SX32(I.Addr + 8);
  Result := False;
end;

function TEECPU.OpBLTZALL(I: PEEInst): Boolean;
begin
  var Taken := Int64(S.GPR[I.S].Lo) < 0;
  S.GPR[31].Lo := SX32(I.Addr + 8);
  if Taken then
  begin
    FBranchTaken := True;
    FBranchTarget := I.Imm;
    Exit(False);
  end;
  FStop := StopSkip;
  Result := True;
end;

function TEECPU.OpBGEZALL(I: PEEInst): Boolean;
begin
  var Taken := Int64(S.GPR[I.S].Lo) >= 0;
  S.GPR[31].Lo := SX32(I.Addr + 8);
  if Taken then
  begin
    FBranchTaken := True;
    FBranchTarget := I.Imm;
    Exit(False);
  end;
  FStop := StopSkip;
  Result := True;
end;

function TEECPU.OpJ(I: PEEInst): Boolean;
begin
  FBranchTaken := True;
  FBranchTarget := I.Imm;
  Result := False;
end;

function TEECPU.OpJAL(I: PEEInst): Boolean;
begin
  FBranchTaken := True;
  FBranchTarget := I.Imm;
  S.GPR[31].Lo := SX32(I.Addr + 8);
  Result := False;
end;

function TEECPU.OpBEQ(I: PEEInst): Boolean;
begin
  FBranchTaken := S.GPR[I.S].Lo = S.GPR[I.T].Lo;
  FBranchTarget := I.Imm;
  Result := False;
end;

function TEECPU.OpBNE(I: PEEInst): Boolean;
begin
  FBranchTaken := S.GPR[I.S].Lo <> S.GPR[I.T].Lo;
  FBranchTarget := I.Imm;
  Result := False;
end;

function TEECPU.OpBLEZ(I: PEEInst): Boolean;
begin
  FBranchTaken := Int64(S.GPR[I.S].Lo) <= 0;
  FBranchTarget := I.Imm;
  Result := False;
end;

function TEECPU.OpBGTZ(I: PEEInst): Boolean;
begin
  FBranchTaken := Int64(S.GPR[I.S].Lo) > 0;
  FBranchTarget := I.Imm;
  Result := False;
end;

function TEECPU.OpBEQL(I: PEEInst): Boolean;
begin
  if S.GPR[I.S].Lo = S.GPR[I.T].Lo then
  begin
    FBranchTaken := True;
    FBranchTarget := I.Imm;
    Exit(False);
  end;
  FStop := StopSkip;
  Result := True;
end;

function TEECPU.OpBNEL(I: PEEInst): Boolean;
begin
  if S.GPR[I.S].Lo <> S.GPR[I.T].Lo then
  begin
    FBranchTaken := True;
    FBranchTarget := I.Imm;
    Exit(False);
  end;
  FStop := StopSkip;
  Result := True;
end;

function TEECPU.OpBLEZL(I: PEEInst): Boolean;
begin
  if Int64(S.GPR[I.S].Lo) <= 0 then
  begin
    FBranchTaken := True;
    FBranchTarget := I.Imm;
    Exit(False);
  end;
  FStop := StopSkip;
  Result := True;
end;

function TEECPU.OpBGTZL(I: PEEInst): Boolean;
begin
  if Int64(S.GPR[I.S].Lo) > 0 then
  begin
    FBranchTaken := True;
    FBranchTarget := I.Imm;
    Exit(False);
  end;
  FStop := StopSkip;
  Result := True;
end;

{ Immediate arithmetic: Imm is sign-extended to 32 bits, zero-extended for
  the logical operations, shifted for LUI. }

function TEECPU.OpADDI(I: PEEInst): Boolean;
begin
  var Sum := Int64(Integer(Cardinal(S.GPR[I.S].Lo))) + Int64(Integer(I.Imm));
  if (Sum < Low(Integer)) or (Sum > High(Integer)) then
    Exit(Raise_(I, EEExcOverflow));
  S.GPR[I.T].Lo := UInt64(Sum);
  Result := False;
end;

function TEECPU.OpADDIU(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := SX32(Add32(Cardinal(S.GPR[I.S].Lo), I.Imm));
  Result := False;
end;

function TEECPU.OpSLTI(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := Ord(Int64(S.GPR[I.S].Lo) < Int64(Integer(I.Imm)));
  Result := False;
end;

function TEECPU.OpSLTIU(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := Ord(S.GPR[I.S].Lo < SX32(I.Imm));
  Result := False;
end;

function TEECPU.OpANDI(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := S.GPR[I.S].Lo and I.Imm;
  Result := False;
end;

function TEECPU.OpORI(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := S.GPR[I.S].Lo or I.Imm;
  Result := False;
end;

function TEECPU.OpXORI(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := S.GPR[I.S].Lo xor I.Imm;
  Result := False;
end;

function TEECPU.OpLUI(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := SX32(I.Imm);
  Result := False;
end;

function TEECPU.OpDADDI(I: PEEInst): Boolean;
begin
  var A := S.GPR[I.S].Lo;
  var B := SX32(I.Imm);
  var R := Add64(A, B);
  if (((A xor R) and (B xor R)) shr 63) <> 0 then
    Exit(Raise_(I, EEExcOverflow));
  S.GPR[I.T].Lo := R;
  Result := False;
end;

function TEECPU.OpDADDIU(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := Add64(S.GPR[I.S].Lo, SX32(I.Imm));
  Result := False;
end;

{ Loads and stores }

function TEECPU.OpLB(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FReadMap[A shr 12];
  if P <> nil then
  begin
    S.GPR[I.T].Lo := SX8(P[A and $FFF]);
    Exit(False);
  end;
  Result := LoadSlow(I, A, 1, V);
  if not Result then
    S.GPR[I.T].Lo := SX8(V);
end;

function TEECPU.OpLBU(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FReadMap[A shr 12];
  if P <> nil then
  begin
    S.GPR[I.T].Lo := P[A and $FFF];
    Exit(False);
  end;
  Result := LoadSlow(I, A, 1, V);
  if not Result then
    S.GPR[I.T].Lo := Byte(V);
end;

function TEECPU.OpLH(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FReadMap[A shr 12];
  if (P <> nil) and ((A and 1) = 0) then
  begin
    S.GPR[I.T].Lo := SX16(PWord(P + (A and $FFF))^);
    Exit(False);
  end;
  Result := LoadSlow(I, A, 2, V);
  if not Result then
    S.GPR[I.T].Lo := SX16(V);
end;

function TEECPU.OpLHU(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FReadMap[A shr 12];
  if (P <> nil) and ((A and 1) = 0) then
  begin
    S.GPR[I.T].Lo := PWord(P + (A and $FFF))^;
    Exit(False);
  end;
  Result := LoadSlow(I, A, 2, V);
  if not Result then
    S.GPR[I.T].Lo := Word(V);
end;

function TEECPU.OpLW(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FReadMap[A shr 12];
  if (P <> nil) and ((A and 3) = 0) then
  begin
    S.GPR[I.T].Lo := SX32(PCardinal(P + (A and $FFF))^);
    Exit(False);
  end;
  Result := LoadSlow(I, A, 4, V);
  if not Result then
    S.GPR[I.T].Lo := SX32(V);
end;

function TEECPU.OpLWU(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FReadMap[A shr 12];
  if (P <> nil) and ((A and 3) = 0) then
  begin
    S.GPR[I.T].Lo := PCardinal(P + (A and $FFF))^;
    Exit(False);
  end;
  Result := LoadSlow(I, A, 4, V);
  if not Result then
    S.GPR[I.T].Lo := Cardinal(V);
end;

function TEECPU.OpLD(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FReadMap[A shr 12];
  if (P <> nil) and ((A and 7) = 0) then
  begin
    S.GPR[I.T].Lo := PUInt64(P + (A and $FFF))^;
    Exit(False);
  end;
  Result := LoadSlow(I, A, 8, V);
  if not Result then
    S.GPR[I.T].Lo := V;
end;

function TEECPU.OpLQ(I: PEEInst): Boolean;
var
  V: TPS2Reg128;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm) and not Cardinal(15);
  var P := FReadMap[A shr 12];
  if P <> nil then
  begin
    S.GPR[I.T] := PPS2Reg128(P + (A and $FFF))^;
    Exit(False);
  end;
  Result := Load128(I, A, V);
  if not Result then
    S.GPR[I.T] := V;
end;

const
  LWLMask: array[0..3] of Cardinal = ($00FFFFFF, $0000FFFF, $000000FF, $00000000);
  LWRMask: array[0..3] of Cardinal = ($00000000, $FF000000, $FFFF0000, $FFFFFF00);
  SWLMask: array[0..3] of Cardinal = ($FFFFFF00, $FFFF0000, $FF000000, $00000000);
  SWRMask: array[0..3] of Cardinal = ($00000000, $000000FF, $0000FFFF, $00FFFFFF);

function TEECPU.OpLWL(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  Result := LoadSlow(I, A and not Cardinal(3), 4, V);
  if Result then
    Exit;
  var Shift := A and 3;
  var R := (Cardinal(S.GPR[I.T].Lo) and LWLMask[Shift]) or (Cardinal(V) shl (24 - Shift * 8));
  S.GPR[I.T].Lo := SX32(R);
end;

function TEECPU.OpLWR(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  Result := LoadSlow(I, A and not Cardinal(3), 4, V);
  if Result then
    Exit;
  var Shift := A and 3;
  var R := (Cardinal(S.GPR[I.T].Lo) and LWRMask[Shift]) or (Cardinal(V) shr (Shift * 8));
  if Shift = 0 then
    S.GPR[I.T].Lo := SX32(R)
  else
    S.GPR[I.T].Lo := (S.GPR[I.T].Lo and $FFFFFFFF00000000) or R;
end;

function TEECPU.OpLDL(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  Result := LoadSlow(I, A and not Cardinal(7), 8, V);
  if Result then
    Exit;
  var Shift := A and 7;
  S.GPR[I.T].Lo := (S.GPR[I.T].Lo and (UInt64($00FFFFFFFFFFFFFF) shr (Shift * 8))) or (V shl (56 - Shift * 8));
end;

function TEECPU.OpLDR(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  Result := LoadSlow(I, A and not Cardinal(7), 8, V);
  if Result then
    Exit;
  var Shift := A and 7;
  var Mask: UInt64 := 0;
  if Shift <> 0 then
    Mask := UInt64($FFFFFFFFFFFFFFFF) shl (64 - Shift * 8);
  S.GPR[I.T].Lo := (S.GPR[I.T].Lo and Mask) or (V shr (Shift * 8));
end;

function TEECPU.OpSB(I: PEEInst): Boolean;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FWriteMap[A shr 12];
  if P <> nil then
  begin
    P[A and $FFF] := Byte(S.GPR[I.T].Lo);
    Inc(FGenMap[A shr 12]^);
    Exit(False);
  end;
  Result := StoreSlow(I, A, 1, S.GPR[I.T].Lo);
end;

function TEECPU.OpSH(I: PEEInst): Boolean;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FWriteMap[A shr 12];
  if (P <> nil) and ((A and 1) = 0) then
  begin
    PWord(P + (A and $FFF))^ := Word(S.GPR[I.T].Lo);
    Inc(FGenMap[A shr 12]^);
    Exit(False);
  end;
  Result := StoreSlow(I, A, 2, S.GPR[I.T].Lo);
end;

function TEECPU.OpSW(I: PEEInst): Boolean;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FWriteMap[A shr 12];
  if (P <> nil) and ((A and 3) = 0) then
  begin
    PCardinal(P + (A and $FFF))^ := Cardinal(S.GPR[I.T].Lo);
    Inc(FGenMap[A shr 12]^);
    Exit(False);
  end;
  Result := StoreSlow(I, A, 4, S.GPR[I.T].Lo);
end;

function TEECPU.OpSD(I: PEEInst): Boolean;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FWriteMap[A shr 12];
  if (P <> nil) and ((A and 7) = 0) then
  begin
    PUInt64(P + (A and $FFF))^ := S.GPR[I.T].Lo;
    Inc(FGenMap[A shr 12]^);
    Exit(False);
  end;
  Result := StoreSlow(I, A, 8, S.GPR[I.T].Lo);
end;

function TEECPU.OpSQ(I: PEEInst): Boolean;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm) and not Cardinal(15);
  var P := FWriteMap[A shr 12];
  if P <> nil then
  begin
    PPS2Reg128(P + (A and $FFF))^ := S.GPR[I.T];
    Inc(FGenMap[A shr 12]^);
    Exit(False);
  end;
  Result := Store128(I, A, S.GPR[I.T]);
end;

function TEECPU.OpSWL(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var Base := A and not Cardinal(3);
  if (FPhys[Base shr 12] and PhysValid) = 0 then
    Exit(AddressFault(I, A, EEExcTLBS));
  Result := LoadSlow(I, Base, 4, V);
  if Result then
    Exit;
  var Shift := A and 3;
  var M := (Cardinal(S.GPR[I.T].Lo) shr (24 - Shift * 8)) or (Cardinal(V) and SWLMask[Shift]);
  Result := StoreSlow(I, Base, 4, M);
end;

function TEECPU.OpSWR(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var Base := A and not Cardinal(3);
  if (FPhys[Base shr 12] and PhysValid) = 0 then
    Exit(AddressFault(I, A, EEExcTLBS));
  Result := LoadSlow(I, Base, 4, V);
  if Result then
    Exit;
  var Shift := A and 3;
  var M := (Cardinal(S.GPR[I.T].Lo) shl (Shift * 8)) or (Cardinal(V) and SWRMask[Shift]);
  Result := StoreSlow(I, Base, 4, M);
end;

function TEECPU.OpSDL(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var Base := A and not Cardinal(7);
  if (FPhys[Base shr 12] and PhysValid) = 0 then
    Exit(AddressFault(I, A, EEExcTLBS));
  Result := LoadSlow(I, Base, 8, V);
  if Result then
    Exit;
  var Shift := A and 7;
  var Mask: UInt64 := 0;
  if Shift < 7 then
    Mask := UInt64($FFFFFFFFFFFFFFFF) shl ((Shift + 1) * 8);
  var M := (S.GPR[I.T].Lo shr (56 - Shift * 8)) or (V and Mask);
  Result := StoreSlow(I, Base, 8, M);
end;

function TEECPU.OpSDR(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var Base := A and not Cardinal(7);
  if (FPhys[Base shr 12] and PhysValid) = 0 then
    Exit(AddressFault(I, A, EEExcTLBS));
  Result := LoadSlow(I, Base, 8, V);
  if Result then
    Exit;
  var Shift := A and 7;
  var Mask: UInt64 := 0;
  if Shift > 0 then
    Mask := UInt64($FFFFFFFFFFFFFFFF) shr (64 - Shift * 8);
  var M := (S.GPR[I.T].Lo shl (Shift * 8)) or (V and Mask);
  Result := StoreSlow(I, Base, 8, M);
end;

function TEECPU.OpLWC1(I: PEEInst): Boolean;
var
  V: UInt64;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FReadMap[A shr 12];
  if (P <> nil) and ((A and 3) = 0) then
  begin
    S.FPR[I.Op shr 16 and 31] := PCardinal(P + (A and $FFF))^;
    Exit(False);
  end;
  Result := LoadSlow(I, A, 4, V);
  if not Result then
    S.FPR[I.Op shr 16 and 31] := Cardinal(V);
end;

function TEECPU.OpSWC1(I: PEEInst): Boolean;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  var P := FWriteMap[A shr 12];
  if (P <> nil) and ((A and 3) = 0) then
  begin
    PCardinal(P + (A and $FFF))^ := S.FPR[I.Op shr 16 and 31];
    Inc(FGenMap[A shr 12]^);
    Exit(False);
  end;
  Result := StoreSlow(I, A, 4, S.FPR[I.Op shr 16 and 31]);
end;

function TEECPU.OpLQC2(I: PEEInst): Boolean;
var
  V: TPS2Reg128;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  Result := Load128(I, A, V);
  if not Result and ((I.Op shr 16 and 31) <> 0) then
  begin
    FCop2.Sync;
    FCop2.VF[I.Op shr 16 and 31] := V;
    FCop2.VFWritten := FCop2.VFWritten or (Cardinal(1) shl (I.Op shr 16 and 31));
  end;
end;

function TEECPU.OpSQC2(I: PEEInst): Boolean;
begin
  var A := Add32(Cardinal(S.GPR[I.S].Lo), I.Imm);
  FCop2.Sync;
  Result := Store128(I, A, FCop2.VF[I.Op shr 16 and 31]);
end;

{ COP0 }

function TEECPU.PerfCounter(Which: Integer): Cardinal;
begin
  // Counters with event 1 (processor cycles) in any enabled mode count EE
  // cycles while PCCR.CTE is set.
  var Base := S.PCR0;
  var Ctl := S.PCCR;
  var Events := (Ctl shr 5) and $1F;
  var Modes := (Ctl shr 1) and $F;
  if Which = 1 then
  begin
    Base := S.PCR1;
    Events := (Ctl shr 15) and $1F;
    Modes := (Ctl shr 11) and $F;
  end;
  Result := Base;
  if ((Ctl and $80000000) <> 0) and (Events = 1) and (Modes <> 0) then
    Result := Cardinal(UInt64(Base) + UInt64(Now^ - S.PerfBase));
end;

procedure TEECPU.SetPerfCounter(Which: Integer; Value: Cardinal);
begin
  // Rebase the other counter to its current value.
  var Other := PerfCounter(1 - Which);
  if Which = 0 then
  begin
    S.PCR0 := Value;
    S.PCR1 := Other;
  end
  else
  begin
    S.PCR1 := Value;
    S.PCR0 := Other;
  end;
  S.PerfBase := Now^;
end;

function TEECPU.ReadCOP0(Index: Integer; Op: Cardinal): Cardinal;
begin
  case Index of
    C0Count:
      Result := GetCount;
    C0Debug:
      Result := 0;
    C0Perf:
      if (Op and 1) = 0 then
        Result := S.PCCR
      else
        Result := PerfCounter(Integer((Op shr 1) and 1));
  else
    Result := S.COP0[Index];
  end;
end;

procedure TEECPU.WriteCOP0(Index: Integer; Op, Value: Cardinal);
begin
  case Index of
    C0Index:
      S.COP0[C0Index] := Value and $8000003F;
    C0EntryLo0:
      S.COP0[C0EntryLo0] := Value and $8FFFFFFF;
    C0EntryLo1:
      S.COP0[C0EntryLo1] := Value and $0FFFFFFF;
    C0Context:
      S.COP0[C0Context] := (S.COP0[C0Context] and $007FFFF0) or (Value and $FF800000);
    C0PageMask:
      S.COP0[C0PageMask] := Value and $01FFE000;
    C0Wired:
      S.COP0[C0Wired] := Value and $3F;
    C0Count:
      S.CountBase := Now^ - Int64(Value);
    C0EntryHi:
      S.COP0[C0EntryHi] := Value and $FFFFE0FF;
    C0Compare:
      begin
        S.COP0[C0Compare] := Value;
        S.COP0[C0Cause] := S.COP0[C0Cause] and not Cardinal(EECauseIP7);
        UpdateInterrupts;
        FExitRequest := True;
      end;
    C0Status:
      begin
        S.COP0[C0Status] := Value and $F07BFC1F;
        UpdateInterrupts;
      end;
    C0Cause:
      begin
        S.COP0[C0Cause] := (S.COP0[C0Cause] and not Cardinal($300)) or (Value and $300);
        UpdateInterrupts;
      end;
    C0EPC, C0ErrorEPC, C0TagLo, C0TagHi, C0BadPAddr:
      S.COP0[Index] := Value;
    C0Config:
      S.COP0[C0Config] := (S.COP0[C0Config] and not Cardinal($7007)) or (Value and $7007);
    C0Debug:
      ;
    C0Perf:
      if (Op and 1) = 0 then
      begin
        if ((Op shr 1) and $1F) = 0 then
        begin
          var C0 := PerfCounter(0);
          var C1 := PerfCounter(1);
          S.PCR0 := C0;
          S.PCR1 := C1;
          S.PerfBase := Now^;
          S.PCCR := Value and $800FFBFE;
        end;
      end
      else
        SetPerfCounter(Integer((Op shr 1) and 1), Value);
  end;
end;

function TEECPU.OpCOP0(I: PEEInst): Boolean;
begin
  var Op := I.Op;
  var Rd := Integer((Op shr 11) and 31);
  case (Op shr 21) and 31 of
    0:
      S.GPR[I.T].Lo := SX32(ReadCOP0(Rd, Op));
    4:
      WriteCOP0(Rd, Op, Cardinal(S.GPR[I.T].Lo));
    16..31:
      case Op and $3F of
        1:
          begin
            var E := S.TLB[(S.COP0[C0Index] and 63) mod 48];
            S.COP0[C0PageMask] := E.PageMask;
            S.COP0[C0EntryHi] := E.EntryHi;
            S.COP0[C0EntryLo0] := E.EntryLo0;
            S.COP0[C0EntryLo1] := E.EntryLo1;
          end;
        2, 6:
          begin
            var E: TEETLBEntry;
            E.PageMask := S.COP0[C0PageMask];
            E.EntryHi := S.COP0[C0EntryHi];
            E.EntryLo0 := S.COP0[C0EntryLo0];
            E.EntryLo1 := S.COP0[C0EntryLo1];
            var Index := Integer(S.COP0[C0Index] and 63) mod 48;
            if (Op and $3F) = 6 then
            begin
              var R := Integer(S.COP0[C0Random]);
              if (R <= Integer(S.COP0[C0Wired])) or (R > 47) then
                R := 47
              else
                Dec(R);
              S.COP0[C0Random] := Cardinal(R);
              Index := R;
            end;
            WriteTLB(Index, E);
          end;
        8:
          begin
            var Found: Cardinal := $80000000;
            for var K := 0 to 47 do
            begin
              var Mask := S.TLB[K].PageMask or $1FFF;
              if ((S.TLB[K].EntryHi xor S.COP0[C0EntryHi]) and not Mask and $FFFFE000) = 0 then
              begin
                Found := Cardinal(K);
                Break;
              end;
            end;
            S.COP0[C0Index] := Found;
          end;
      end;
  end;
  FStop := StopLeave;
  Result := True;
end;

function TEECPU.OpERET(I: PEEInst): Boolean;
begin
  var SR := S.COP0[C0Status];
  if (SR and EESRERL) <> 0 then
  begin
    S.PC := S.COP0[C0ErrorEPC];
    S.COP0[C0Status] := SR and not Cardinal(EESRERL);
  end
  else
  begin
    S.PC := S.COP0[C0EPC];
    S.COP0[C0Status] := SR and not Cardinal(EESREXL);
  end;
  UpdateInterrupts;
  FStop := StopPC;
  Result := True;
end;

function TEECPU.OpEI(I: PEEInst): Boolean;
begin
  var SR := S.COP0[C0Status];
  if ((SR and (EESREXL or EESRERL)) <> 0) or ((SR and EESRKSU) = 0) or ((SR and EESREDI) <> 0) then
    S.COP0[C0Status] := SR or EESREIE;
  UpdateInterrupts;
  FStop := StopLeave;
  Result := True;
end;

function TEECPU.OpDI(I: PEEInst): Boolean;
begin
  var SR := S.COP0[C0Status];
  if ((SR and (EESREXL or EESRERL)) <> 0) or ((SR and EESRKSU) = 0) or ((SR and EESREDI) <> 0) then
    S.COP0[C0Status] := SR and not Cardinal(EESREIE);
  UpdateInterrupts;
  Result := False;
end;

function TEECPU.OpBC0(I: PEEInst): Boolean;
begin
  var Cond := FBus.CPCond0;
  if (I.Op and $10000) = 0 then
    Cond := not Cond;
  if (I.Op and $20000) <> 0 then
  begin
    if not Cond then
    begin
      FStop := StopSkip;
      Exit(True);
    end;
  end;
  FBranchTaken := Cond;
  FBranchTarget := I.Imm;
  Result := False;
end;

{ COP1: S = fs, T = ft (or the GPR rt for transfers), D = fd. }

// D was computed with the host rounding toward zero; the 24-bit result
// truncates its 53-bit mantissa, which composes to the same truncation.
function TEECPU.FPUResult(D: Double; Overflow, Underflow: Cardinal): Cardinal;
begin
  var B := PUInt64(@D)^;
  var Sign := Cardinal(B shr 32) and $80000000;
  if (B and $7FFFFFFFFFFFFFFF) = 0 then
    Exit(Sign);
  var E := Integer((B shr 52) and $7FF) - (1023 - 127);
  if E > 255 then
  begin
    S.FCR31 := S.FCR31 or Overflow;
    Exit(Sign or $7FFFFFFF);
  end;
  if E <= 0 then
  begin
    S.FCR31 := S.FCR31 or Underflow;
    Exit(Sign);
  end;
  Result := Sign or (Cardinal(E) shl 23) or (Cardinal(B shr 29) and $7FFFFF);
end;

// DIV.S, SQRT.S and the steps of RSQRT.S round to nearest, unlike the
// truncating adder and multiplier (hardware results in ps2autotests'
// cpu/ee_fpu). A quotient or root of 24-bit values is never exactly halfway
// and lies far enough from it that the host double, in any rounding mode,
// has the right first dropped bit; that bit decides. No O/U flags are set.
function PS2FloatNearest(D: Double): Cardinal;
begin
  var B := PUInt64(@D)^;
  var Sign := Cardinal(B shr 32) and $80000000;
  if (B and $7FFFFFFFFFFFFFFF) = 0 then
    Exit(Sign);
  var E := Integer((B shr 52) and $7FF) - (1023 - 127);
  if E > 255 then
    Exit(Sign or $7FFFFFFF);
  if E <= 0 then
    Exit(Sign);
  var Bits := (Cardinal(E) shl 23) or (Cardinal(B shr 29) and $7FFFFF);
  if (B and (UInt64(1) shl 28)) <> 0 then
    if Bits = $7FFFFFFF then
      Bits := $7FFFFFFF  // exponent 255 is the top of the range: saturate
    else
      Inc(Bits);         // a mantissa carry correctly raises the exponent
  Result := Sign or Bits;
end;

function TEECPU.FPUDivide(A, B: Cardinal): Cardinal;
begin
  Result := PS2FloatNearest(EEFloatIn(A) / EEFloatIn(B));
end;

// The square root of |V|; zero and exponent-zero inputs give +0.
function TEECPU.FPURoot(V: Cardinal): Cardinal;
begin
  if (V and $7F800000) = 0 then
    Exit(0);
  Result := PS2FloatNearest(Sqrt(EEFloatIn(V and $7FFFFFFF)));
end;

function TEECPU.FAdd(A, B: Cardinal): Cardinal;
var
  Flags: Cardinal;
begin
  Result := PS2FloatAdd(A, B, Flags);
  if (Flags and 1) <> 0 then
    S.FCR31 := S.FCR31 or FCROverflow or FCRStickyOverflow
  else if (Flags and 2) <> 0 then
    S.FCR31 := S.FCR31 or FCRUnderflow or FCRStickyUnderflow;
end;

function TEECPU.OpMFC1(I: PEEInst): Boolean;
begin
  S.GPR[I.T].Lo := SX32(S.FPR[I.S]);
  Result := False;
end;

function TEECPU.OpMTC1(I: PEEInst): Boolean;
begin
  S.FPR[I.S] := Cardinal(S.GPR[I.T].Lo);
  Result := False;
end;

function TEECPU.OpCFC1(I: PEEInst): Boolean;
begin
  // FCR0 answers for 0..15, FCR31 for 16..31.
  if I.S >= 16 then
    S.GPR[I.T].Lo := SX32(S.FCR31)
  else
    S.GPR[I.T].Lo := $2E30;
  Result := False;
end;

function TEECPU.OpCTC1(I: PEEInst): Boolean;
begin
  if I.S >= 16 then
    S.FCR31 := (Cardinal(S.GPR[I.T].Lo) and $0083C078) or $01000001;
  Result := False;
end;

function TEECPU.OpBC1(I: PEEInst): Boolean;
begin
  var Cond := (S.FCR31 and FCRCondition) <> 0;
  if (I.Op and $10000) = 0 then
    Cond := not Cond;
  if (I.Op and $20000) <> 0 then
  begin
    if not Cond then
    begin
      FStop := StopSkip;
      Exit(True);
    end;
  end;
  FBranchTaken := Cond;
  FBranchTarget := I.Imm;
  Result := False;
end;

const
  FlagsOU = FCROverflow or FCRUnderflow;
  SetO = FCROverflow or FCRStickyOverflow;
  SetU = FCRUnderflow or FCRStickyUnderflow;

function TEECPU.OpFADD(I: PEEInst): Boolean;
begin
  S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
  S.FPR[I.D] := FAdd(S.FPR[I.S], S.FPR[I.T]);
  Result := False;
end;

function TEECPU.FMul(Fs, Ft: Cardinal): Cardinal;
begin
  Result := FPUResult(EEFloatIn(Fs) * EEFloatIn(Ft), SetO, SetU);
  if PS2MulLosesBit(Fs, Ft) then
    Dec(Result);
end;

function TEECPU.OpFMUL(I: PEEInst): Boolean;
begin
  S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
  S.FPR[I.D] := FMul(S.FPR[I.S], S.FPR[I.T]);
  Result := False;
end;

function TEECPU.OpFMOV(I: PEEInst): Boolean;
begin
  S.FPR[I.D] := S.FPR[I.S];
  Result := False;
end;

function PS2FloatKey(V: Cardinal): Integer;
begin
  if (V and $80000000) <> 0 then
    Result := -Integer(V and $7FFFFFFF) - 1
  else
    Result := Integer(V);
end;

function TEECPU.MultiplyAdd(I: PEEInst; Op: Cardinal): Boolean;
begin
  S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
  var P := FMul(S.FPR[I.S], S.FPR[I.T]);
  if (Op and 1) <> 0 then
    P := P xor $80000000;
  var R: Cardinal;
  // An overflowing product is the result itself; ACC is not added to it
  // (ps2autotests cpu/ee_fpu muldiv on hardware).
  if (S.FCR31 and FCROverflow) <> 0 then
    R := P
  else
    R := FAdd(S.ACC, P);
  if (Op and 2) <> 0 then
    S.ACC := R
  else
    S.FPR[I.D] := R;
  Result := False;
end;

function TEECPU.OpFPU(I: PEEInst): Boolean;
begin
  var Op := I.Op;
  var Fs := S.FPR[I.S];
  var Ft := S.FPR[I.T];
  if ((Op shr 21) and 31) = $14 then
  begin
    // CVT.S.W
    if (Op and $3F) = $20 then
      S.FPR[I.D] := FPUResult(Integer(Fs), 0, 0)
    else
      Exit(Raise_(I, EEExcReserved));
    Exit(False);
  end;
  case Op and $3F of
    $00:
      Exit(OpFADD(I));
    $01:
      begin
        S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
        S.FPR[I.D] := FAdd(Fs, Ft xor $80000000);
      end;
    $02:
      Exit(OpFMUL(I));
    $03:
      begin
        S.FCR31 := S.FCR31 and not Cardinal(FCRInvalid or FCRDivide);
        if (Ft and $7F800000) = 0 then
        begin
          if (Fs and $7F800000) = 0 then
            S.FCR31 := S.FCR31 or FCRInvalid or FCRStickyInvalid
          else
            S.FCR31 := S.FCR31 or FCRDivide or FCRStickyDivide;
          S.FPR[I.D] := ((Fs xor Ft) and $80000000) or $7FFFFFFF;
        end
        else
          S.FPR[I.D] := FPUDivide(Fs, Ft);
      end;
    $04:
      begin
        S.FCR31 := S.FCR31 and not Cardinal(FCRInvalid or FCRDivide);
        if ((Ft and $7F800000) <> 0) and ((Ft and $80000000) <> 0) then
          S.FCR31 := S.FCR31 or FCRInvalid or FCRStickyInvalid;
        S.FPR[I.D] := FPURoot(Ft);
      end;
    $05:
      begin
        S.FPR[I.D] := Fs and $7FFFFFFF;
        S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
      end;
    $06:
      S.FPR[I.D] := Fs;
    $07:
      begin
        S.FPR[I.D] := Fs xor $80000000;
        S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
      end;
    $16:
      begin
        S.FCR31 := S.FCR31 and not Cardinal(FCRInvalid or FCRDivide);
        if (Ft and $7F800000) = 0 then
        begin
          S.FCR31 := S.FCR31 or FCRDivide or FCRStickyDivide;
          S.FPR[I.D] := (Fs and $80000000) or $7FFFFFFF;
        end
        else
        begin
          if (Ft and $80000000) <> 0 then
            S.FCR31 := S.FCR31 or FCRInvalid or FCRStickyInvalid;
          // Fs times the reciprocal of the root: the root and reciprocal
          // round to nearest, the product truncates like MUL.S. This model
          // reproduces every hardware result in ps2autotests' sqrt test.
          S.FPR[I.D] := FPUResult(EEFloatIn(Fs) * EEFloatIn(FPUDivide($3F800000, FPURoot(Ft))), 0, 0);
        end;
      end;
    $18:
      begin
        S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
        S.ACC := FAdd(Fs, Ft);
      end;
    $19:
      begin
        S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
        S.ACC := FAdd(Fs, Ft xor $80000000);
      end;
    $1A:
      begin
        S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
        S.ACC := FPUResult(EEFloatIn(Fs) * EEFloatIn(Ft), SetO, SetU);
        if PS2MulLosesBit(Fs, Ft) then
          Dec(S.ACC);
      end;
    $1C:
      Exit(MultiplyAdd(I, 0));
    $1D:
      Exit(MultiplyAdd(I, 1));
    $1E:
      Exit(MultiplyAdd(I, 2));
    $1F:
      Exit(MultiplyAdd(I, 3));
    $24:
      begin
        if ((Fs shr 23) and $FF) >= $9E then
        begin
          if (Fs and $80000000) <> 0 then
            S.FPR[I.D] := $80000000
          else
            S.FPR[I.D] := $7FFFFFFF;
        end
        else
          S.FPR[I.D] := Cardinal(Integer(Trunc(EEFloatIn(Fs))));
      end;
    $28:
      begin
        if PS2FloatKey(Fs) >= PS2FloatKey(Ft) then
          S.FPR[I.D] := Fs
        else
          S.FPR[I.D] := Ft;
        S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
      end;
    $29:
      begin
        if PS2FloatKey(Fs) <= PS2FloatKey(Ft) then
          S.FPR[I.D] := Fs
        else
          S.FPR[I.D] := Ft;
        S.FCR31 := S.FCR31 and not Cardinal(FlagsOU);
      end;
    $30:
      S.FCR31 := S.FCR31 and not Cardinal(FCRCondition);
    $32, $34, $36:
      begin
        var A := EEFloatIn(Fs);
        var B := EEFloatIn(Ft);
        var C: Boolean;
        case Op and $3F of
          $32:
            C := A = B;
          $34:
            C := A < B;
        else
          C := A <= B;
        end;
        if C then
          S.FCR31 := S.FCR31 or FCRCondition
        else
          S.FCR31 := S.FCR31 and not Cardinal(FCRCondition);
      end;
  else
    Exit(Raise_(I, EEExcReserved));
  end;
  Result := False;
end;

{ COP2 transfers }

function TEECPU.OpCOP2(I: PEEInst): Boolean;
begin
  var Op := I.Op;
  var Fs := Integer((Op shr 11) and 31);
  case (Op shr 21) and 31 of
    1:
      begin
        if (Op and 1) <> 0 then
          FCop2.Interlock
        else
          FCop2.Sync;
        S.GPR[I.T] := FCop2.VF[Fs];
      end;
    2:
      begin
        if (Op and 1) <> 0 then
          FCop2.Interlock
        else
          FCop2.Sync;
        S.GPR[I.T].Lo := SX32(FCop2.ReadControl(Fs));
      end;
    5:
      begin
        if (Op and 1) <> 0 then
          FCop2.Interlock
        else
          FCop2.Sync;
        if Fs <> 0 then
        begin
          FCop2.VF[Fs] := S.GPR[I.T];
          FCop2.VFWritten := FCop2.VFWritten or (Cardinal(1) shl Fs);
        end;
      end;
    6:
      begin
        if (Op and 1) <> 0 then
          FCop2.Interlock
        else
          FCop2.Sync;
        FCop2.WriteControl(Fs, Cardinal(S.GPR[I.T].Lo));
        FStop := StopLeave;
        Exit(True);
      end;
    8:
      begin
        FCop2.Sync;
        var Cond := FCop2.Condition;
        if (Op and $10000) = 0 then
          Cond := not Cond;
        if ((Op and $20000) <> 0) and not Cond then
        begin
          FStop := StopSkip;
          Exit(True);
        end;
        FBranchTaken := Cond;
        FBranchTarget := I.Imm;
      end;
    16..31:
      begin
        if not FCop2.Execute(Op) then
          Exit(Raise_(I, EEExcReserved));
        if FExitRequest then
        begin
          FStop := StopLeave;
          Exit(True);
        end;
      end;
  else
    Exit(Raise_(I, EEExcReserved));
  end;
  Result := False;
end;

{ MMI }

function SatS32(V: Int64): Cardinal; inline;
begin
  if V > High(Integer) then
    Result := $7FFFFFFF
  else if V < Low(Integer) then
    Result := $80000000
  else
    Result := Cardinal(Integer(V));
end;

function SatS16(V: Integer): Word; inline;
begin
  if V > 32767 then
    Result := $7FFF
  else if V < -32768 then
    Result := $8000
  else
    Result := Word(V);
end;

function SatS8(V: Integer): Byte; inline;
begin
  if V > 127 then
    Result := $7F
  else if V < -128 then
    Result := $80
  else
    Result := Byte(V);
end;

function LeadingSign(V: Cardinal): Cardinal;
begin
  if Integer(V) < 0 then
    V := not V;
  Result := 0;
  var Bit: Cardinal := $40000000;
  while (Bit <> 0) and ((V and Bit) = 0) do
  begin
    Inc(Result);
    Bit := Bit shr 1;
  end;
end;

procedure WordMulAcc(var Hi, Lo: UInt64; A, B: Integer; Accumulate, Subtract: Boolean; out Full: UInt64);
begin
  var P := Int64(A) * Int64(B);
  if Accumulate then
  begin
    var Acc := Int64((UInt64(Cardinal(Hi)) shl 32) or Cardinal(Lo));
    if Subtract then
      P := Int64(Sub64(UInt64(Acc), UInt64(P)))
    else
      P := Int64(Add64(UInt64(Acc), UInt64(P)));
  end;
  Lo := SX32(UInt64(P));
  Hi := SX32(UInt64(P) shr 32);
  Full := UInt64(P);
end;

function TEECPU.OpMMIKernel(I: PEEInst): Boolean;
begin
  EEMMIKernels[I.Imm].Kernel(@S.GPR[I.S], @S.GPR[I.T], @S.GPR[I.D], I.Sa);
  Result := False;
end;

function TEECPU.OpMMI(I: PEEInst): Boolean;
var
  R: TPS2Reg128;
begin
  var A := S.GPR[I.S];
  var B := S.GPR[I.T];
  case I.Op and $3F of
    $00, $01, $20, $21:
      begin
        var P: UInt64;
        if (I.Op and 1) = 0 then
          P := UInt64(Int64(Integer(A.UW[0])) * Int64(Integer(B.UW[0])))
        else
          P := UInt64(A.UW[0]) * B.UW[0];
        if (I.Op and $20) = 0 then
        begin
          var Acc := (UInt64(Cardinal(S.HI.Lo)) shl 32) or Cardinal(S.LO.Lo);
          Acc := Add64(Acc, P);
          S.LO.Lo := SX32(Acc);
          S.HI.Lo := SX32(Acc shr 32);
          S.GPR[I.D].Lo := S.LO.Lo;
        end
        else
        begin
          var Acc := (UInt64(Cardinal(S.HI.Hi)) shl 32) or Cardinal(S.LO.Hi);
          Acc := Add64(Acc, P);
          S.LO.Hi := SX32(Acc);
          S.HI.Hi := SX32(Acc shr 32);
          S.GPR[I.D].Lo := S.LO.Hi;
        end;
      end;
    $04:
      begin
        S.GPR[I.D].UW[0] := LeadingSign(A.UW[0]);
        S.GPR[I.D].UW[1] := LeadingSign(A.UW[1]);
      end;
    $08:
      Exit(OpMMI0(I));
    $09:
      Exit(OpMMI2(I));
    $10:
      S.GPR[I.D].Lo := S.HI.Hi;
    $11:
      S.HI.Hi := A.Lo;
    $12:
      S.GPR[I.D].Lo := S.LO.Hi;
    $13:
      S.LO.Hi := A.Lo;
    $18:
      begin
        var P := Int64(Integer(A.UW[0])) * Int64(Integer(B.UW[0]));
        S.LO.Hi := SX32(UInt64(P));
        S.HI.Hi := SX32(UInt64(P) shr 32);
        S.GPR[I.D].Lo := S.LO.Hi;
      end;
    $19:
      begin
        var P := UInt64(A.UW[0]) * B.UW[0];
        S.LO.Hi := SX32(P);
        S.HI.Hi := SX32(P shr 32);
        S.GPR[I.D].Lo := S.LO.Hi;
      end;
    $1A:
      DivideSigned(Integer(A.UW[0]), Integer(B.UW[0]), S.LO.Hi, S.HI.Hi);
    $1B:
      DivideUnsigned(A.UW[0], B.UW[0], S.LO.Hi, S.HI.Hi);
    $28:
      Exit(OpMMI1(I));
    $29:
      Exit(OpMMI3(I));
    $30:
      begin
        case I.Sa of
          0:
            begin
              R.UW[0] := S.LO.UW[0];
              R.UW[1] := S.HI.UW[0];
              R.UW[2] := S.LO.UW[2];
              R.UW[3] := S.HI.UW[2];
            end;
          1:
            begin
              R.UW[0] := S.LO.UW[1];
              R.UW[1] := S.HI.UW[1];
              R.UW[2] := S.LO.UW[3];
              R.UW[3] := S.HI.UW[3];
            end;
          2:
            begin
              R.UD[0] := SX32(SatS32(Int64((UInt64(S.HI.UW[0]) shl 32) or S.LO.UW[0])));
              R.UD[1] := SX32(SatS32(Int64((UInt64(S.HI.UW[2]) shl 32) or S.LO.UW[2])));
            end;
          3:
            begin
              R.UH[0] := S.LO.UH[0];
              R.UH[1] := S.LO.UH[2];
              R.UH[2] := S.HI.UH[0];
              R.UH[3] := S.HI.UH[2];
              R.UH[4] := S.LO.UH[4];
              R.UH[5] := S.LO.UH[6];
              R.UH[6] := S.HI.UH[4];
              R.UH[7] := S.HI.UH[6];
            end;
          4:
            begin
              R.UH[0] := SatS16(S.LO.SW[0]);
              R.UH[1] := SatS16(S.LO.SW[1]);
              R.UH[2] := SatS16(S.HI.SW[0]);
              R.UH[3] := SatS16(S.HI.SW[1]);
              R.UH[4] := SatS16(S.LO.SW[2]);
              R.UH[5] := SatS16(S.LO.SW[3]);
              R.UH[6] := SatS16(S.HI.SW[2]);
              R.UH[7] := SatS16(S.HI.SW[3]);
            end;
        else
          Exit(Raise_(I, EEExcReserved));
        end;
        S.GPR[I.D] := R;
      end;
    $31:
      if I.Sa = 0 then
      begin
        S.LO.UW[0] := A.UW[0];
        S.HI.UW[0] := A.UW[1];
        S.LO.UW[2] := A.UW[2];
        S.HI.UW[2] := A.UW[3];
      end
      else
        Exit(Raise_(I, EEExcReserved));
    $34:
      begin
        for var K := 0 to 7 do
          R.UH[K] := Word(B.UH[K] shl (I.Sa and 15));
        S.GPR[I.D] := R;
      end;
    $36:
      begin
        for var K := 0 to 7 do
          R.UH[K] := B.UH[K] shr (I.Sa and 15);
        S.GPR[I.D] := R;
      end;
    $37:
      begin
        for var K := 0 to 7 do
          R.UH[K] := Word(Sar32(Cardinal(Integer(B.SH[K])), I.Sa and 15));
        S.GPR[I.D] := R;
      end;
    $3C:
      begin
        for var K := 0 to 3 do
          R.UW[K] := B.UW[K] shl I.Sa;
        S.GPR[I.D] := R;
      end;
    $3E:
      begin
        for var K := 0 to 3 do
          R.UW[K] := B.UW[K] shr I.Sa;
        S.GPR[I.D] := R;
      end;
    $3F:
      begin
        for var K := 0 to 3 do
          R.UW[K] := Sar32(B.UW[K], I.Sa);
        S.GPR[I.D] := R;
      end;
  else
    Exit(Raise_(I, EEExcReserved));
  end;
  Result := False;
end;

function TEECPU.OpMMI0(I: PEEInst): Boolean;
var
  R: TPS2Reg128;
begin
  var A := S.GPR[I.S];
  var B := S.GPR[I.T];
  case I.Sa of
    0:
      for var K := 0 to 3 do
        R.UW[K] := Add32(A.UW[K], B.UW[K]);
    1:
      for var K := 0 to 3 do
        R.UW[K] := Sub32(A.UW[K], B.UW[K]);
    2:
      for var K := 0 to 3 do
        R.UW[K] := Cardinal(-Ord(A.SW[K] > B.SW[K]));
    3:
      for var K := 0 to 3 do
        if A.SW[K] > B.SW[K] then
          R.UW[K] := A.UW[K]
        else
          R.UW[K] := B.UW[K];
    4:
      for var K := 0 to 7 do
        R.UH[K] := Word(Integer(A.UH[K]) + B.UH[K]);
    5:
      for var K := 0 to 7 do
        R.UH[K] := Word(Integer(A.UH[K]) - B.UH[K]);
    6:
      for var K := 0 to 7 do
        R.UH[K] := Word(-Ord(A.SH[K] > B.SH[K]));
    7:
      for var K := 0 to 7 do
        if A.SH[K] > B.SH[K] then
          R.UH[K] := A.UH[K]
        else
          R.UH[K] := B.UH[K];
    8:
      for var K := 0 to 15 do
        R.UB[K] := Byte(Integer(A.UB[K]) + B.UB[K]);
    9:
      for var K := 0 to 15 do
        R.UB[K] := Byte(Integer(A.UB[K]) - B.UB[K]);
    10:
      for var K := 0 to 15 do
        R.UB[K] := Byte(-Ord(A.SB[K] > B.SB[K]));
    16:
      for var K := 0 to 3 do
        R.UW[K] := SatS32(Int64(A.SW[K]) + B.SW[K]);
    17:
      for var K := 0 to 3 do
        R.UW[K] := SatS32(Int64(A.SW[K]) - B.SW[K]);
    18:
      begin
        R.UW[0] := B.UW[0];
        R.UW[1] := A.UW[0];
        R.UW[2] := B.UW[1];
        R.UW[3] := A.UW[1];
      end;
    19:
      begin
        R.UW[0] := B.UW[0];
        R.UW[1] := B.UW[2];
        R.UW[2] := A.UW[0];
        R.UW[3] := A.UW[2];
      end;
    20:
      for var K := 0 to 7 do
        R.UH[K] := SatS16(Integer(A.SH[K]) + B.SH[K]);
    21:
      for var K := 0 to 7 do
        R.UH[K] := SatS16(Integer(A.SH[K]) - B.SH[K]);
    22:
      for var K := 0 to 3 do
      begin
        R.UH[K * 2] := B.UH[K];
        R.UH[K * 2 + 1] := A.UH[K];
      end;
    23:
      for var K := 0 to 3 do
      begin
        R.UH[K] := B.UH[K * 2];
        R.UH[K + 4] := A.UH[K * 2];
      end;
    24:
      for var K := 0 to 15 do
        R.UB[K] := SatS8(Integer(A.SB[K]) + B.SB[K]);
    25:
      for var K := 0 to 15 do
        R.UB[K] := SatS8(Integer(A.SB[K]) - B.SB[K]);
    26:
      for var K := 0 to 7 do
      begin
        R.UB[K * 2] := B.UB[K];
        R.UB[K * 2 + 1] := A.UB[K];
      end;
    27:
      for var K := 0 to 7 do
      begin
        R.UB[K] := B.UB[K * 2];
        R.UB[K + 8] := A.UB[K * 2];
      end;
    30:
      for var K := 0 to 3 do
      begin
        var X := B.UW[K];
        R.UW[K] := ((X and $1F) shl 3) or (((X shr 5) and $1F) shl 11) or (((X shr 10) and $1F) shl 19) or
          (((X shr 15) and 1) shl 31);
      end;
    31:
      for var K := 0 to 3 do
      begin
        var X := B.UW[K];
        R.UW[K] := ((X shr 3) and $1F) or (((X shr 11) and $1F) shl 5) or (((X shr 19) and $1F) shl 10) or
          (((X shr 31) and 1) shl 15);
      end;
  else
    Exit(Raise_(I, EEExcReserved));
  end;
  S.GPR[I.D] := R;
  Result := False;
end;

function TEECPU.OpMMI1(I: PEEInst): Boolean;
var
  R: TPS2Reg128;
begin
  var A := S.GPR[I.S];
  var B := S.GPR[I.T];
  case I.Sa of
    1:
      for var K := 0 to 3 do
        if B.UW[K] = $80000000 then
          R.UW[K] := $7FFFFFFF
        else if B.SW[K] < 0 then
          R.UW[K] := Cardinal(-B.SW[K])
        else
          R.UW[K] := B.UW[K];
    2:
      for var K := 0 to 3 do
        R.UW[K] := Cardinal(-Ord(A.UW[K] = B.UW[K]));
    3:
      for var K := 0 to 3 do
        if A.SW[K] < B.SW[K] then
          R.UW[K] := A.UW[K]
        else
          R.UW[K] := B.UW[K];
    4:
      begin
        for var K := 0 to 3 do
          R.UH[K] := Word(Integer(A.UH[K]) - B.UH[K]);
        for var K := 4 to 7 do
          R.UH[K] := Word(Integer(A.UH[K]) + B.UH[K]);
      end;
    5:
      for var K := 0 to 7 do
        if B.UH[K] = $8000 then
          R.UH[K] := $7FFF
        else
          R.UH[K] := Word(Abs(Integer(B.SH[K])));
    6:
      for var K := 0 to 7 do
        R.UH[K] := Word(-Ord(A.UH[K] = B.UH[K]));
    7:
      for var K := 0 to 7 do
        if A.SH[K] < B.SH[K] then
          R.UH[K] := A.UH[K]
        else
          R.UH[K] := B.UH[K];
    10:
      for var K := 0 to 15 do
        R.UB[K] := Byte(-Ord(A.UB[K] = B.UB[K]));
    16:
      for var K := 0 to 3 do
        R.UW[K] := Cardinal(Min(UInt64(A.UW[K]) + B.UW[K], UInt64($FFFFFFFF)));
    17:
      for var K := 0 to 3 do
        R.UW[K] := Cardinal(Max(Int64(A.UW[K]) - Int64(B.UW[K]), 0));
    18:
      begin
        R.UW[0] := B.UW[2];
        R.UW[1] := A.UW[2];
        R.UW[2] := B.UW[3];
        R.UW[3] := A.UW[3];
      end;
    20:
      for var K := 0 to 7 do
        R.UH[K] := Word(Min(Integer(A.UH[K]) + B.UH[K], $FFFF));
    21:
      for var K := 0 to 7 do
        R.UH[K] := Word(Max(Integer(A.UH[K]) - B.UH[K], 0));
    22:
      for var K := 0 to 3 do
      begin
        R.UH[K * 2] := B.UH[K + 4];
        R.UH[K * 2 + 1] := A.UH[K + 4];
      end;
    24:
      for var K := 0 to 15 do
        R.UB[K] := Byte(Min(Integer(A.UB[K]) + B.UB[K], $FF));
    25:
      for var K := 0 to 15 do
        R.UB[K] := Byte(Max(Integer(A.UB[K]) - B.UB[K], 0));
    26:
      for var K := 0 to 7 do
      begin
        R.UB[K * 2] := B.UB[K + 8];
        R.UB[K * 2 + 1] := A.UB[K + 8];
      end;
    27:
      begin
        // QFSRV: the low 128 bits of rs:rt shifted right by SA bytes.
        var Sh := Integer(S.SA and 15) * 8;
        if Sh = 0 then
          R := B
        else if Sh < 64 then
        begin
          R.Lo := (B.Lo shr Sh) or (B.Hi shl (64 - Sh));
          R.Hi := (B.Hi shr Sh) or (A.Lo shl (64 - Sh));
        end
        else if Sh = 64 then
        begin
          R.Lo := B.Hi;
          R.Hi := A.Lo;
        end
        else
        begin
          R.Lo := (B.Hi shr (Sh - 64)) or (A.Lo shl (128 - Sh));
          R.Hi := (A.Lo shr (Sh - 64)) or (A.Hi shl (128 - Sh));
        end;
      end;
  else
    Exit(Raise_(I, EEExcReserved));
  end;
  S.GPR[I.D] := R;
  Result := False;
end;

// A halfword product added to (taken from) a LO/HI word, as PMADDH/PMSUBH.
function MulAccHalf(Old: Cardinal; A, B: SmallInt; Sub: Boolean): Cardinal; inline;
begin
  var P := Cardinal(Integer(A) * Integer(B));
  if Sub then
    Result := Sub32(Old, P)
  else
    Result := Add32(Old, P);
end;

function TEECPU.OpMMI2(I: PEEInst): Boolean;
var
  R: TPS2Reg128;
  Full: UInt64;
begin
  var A := S.GPR[I.S];
  var B := S.GPR[I.T];
  case I.Sa of
    0, 4:
      begin
        WordMulAcc(S.HI.Lo, S.LO.Lo, A.SW[0], B.SW[0], True, I.Sa = 4, Full);
        R.Lo := Full;
        WordMulAcc(S.HI.Hi, S.LO.Hi, A.SW[2], B.SW[2], True, I.Sa = 4, Full);
        R.Hi := Full;
      end;
    2:
      begin
        R.Lo := SX32(B.UW[0] shl (A.UW[0] and 31));
        R.Hi := SX32(B.UW[2] shl (A.UW[2] and 31));
      end;
    3:
      begin
        R.Lo := SX32(B.UW[0] shr (A.UW[0] and 31));
        R.Hi := SX32(B.UW[2] shr (A.UW[2] and 31));
      end;
    8:
      R := S.HI;
    9:
      R := S.LO;
    10:
      for var K := 0 to 3 do
      begin
        R.UH[K * 2] := B.UH[K];
        R.UH[K * 2 + 1] := A.UH[K + 4];
      end;
    12:
      begin
        WordMulAcc(S.HI.Lo, S.LO.Lo, A.SW[0], B.SW[0], False, False, Full);
        R.Lo := Full;
        WordMulAcc(S.HI.Hi, S.LO.Hi, A.SW[2], B.SW[2], False, False, Full);
        R.Hi := Full;
      end;
    13:
      begin
        DivideSigned(A.SW[0], B.SW[0], S.LO.Lo, S.HI.Lo);
        DivideSigned(A.SW[2], B.SW[2], S.LO.Hi, S.HI.Hi);
        Exit(False);
      end;
    14:
      begin
        R.Lo := B.Lo;
        R.Hi := A.Lo;
      end;
    16, 20:
      begin
        // Halfword k accumulates into LO/HI word slots 0,1 (LO), 0,1 (HI),
        // 2,3 (LO), 2,3 (HI). (Words put together into 64-bit halves: what
        // reads them next reads those.)
        var Sub := I.Sa = 20;
        var L0 := MulAccHalf(S.LO.UW[0], A.SH[0], B.SH[0], Sub);
        var L1 := MulAccHalf(S.LO.UW[1], A.SH[1], B.SH[1], Sub);
        var H0 := MulAccHalf(S.HI.UW[0], A.SH[2], B.SH[2], Sub);
        var H1 := MulAccHalf(S.HI.UW[1], A.SH[3], B.SH[3], Sub);
        var L2 := MulAccHalf(S.LO.UW[2], A.SH[4], B.SH[4], Sub);
        var L3 := MulAccHalf(S.LO.UW[3], A.SH[5], B.SH[5], Sub);
        var H2 := MulAccHalf(S.HI.UW[2], A.SH[6], B.SH[6], Sub);
        var H3 := MulAccHalf(S.HI.UW[3], A.SH[7], B.SH[7], Sub);
        S.LO.Lo := UInt64(L0) or (UInt64(L1) shl 32);
        S.LO.Hi := UInt64(L2) or (UInt64(L3) shl 32);
        S.HI.Lo := UInt64(H0) or (UInt64(H1) shl 32);
        S.HI.Hi := UInt64(H2) or (UInt64(H3) shl 32);
        S.GPR[I.D].Lo := UInt64(L0) or (UInt64(H0) shl 32);
        S.GPR[I.D].Hi := UInt64(L2) or (UInt64(H2) shl 32);
        Exit(False);
      end;
    17, 21:
      begin
        var P: array[0..7] of Integer;
        for var K := 0 to 7 do
          P[K] := Integer(A.SH[K]) * Integer(B.SH[K]);
        if I.Sa = 17 then
        begin
          S.LO.UW[0] := Add32(Cardinal(P[1]), Cardinal(P[0]));
          S.HI.UW[0] := Add32(Cardinal(P[3]), Cardinal(P[2]));
          S.LO.UW[2] := Add32(Cardinal(P[5]), Cardinal(P[4]));
          S.HI.UW[2] := Add32(Cardinal(P[7]), Cardinal(P[6]));
        end
        else
        begin
          S.LO.UW[0] := Sub32(Cardinal(P[1]), Cardinal(P[0]));
          S.HI.UW[0] := Sub32(Cardinal(P[3]), Cardinal(P[2]));
          S.LO.UW[2] := Sub32(Cardinal(P[5]), Cardinal(P[4]));
          S.HI.UW[2] := Sub32(Cardinal(P[7]), Cardinal(P[6]));
        end;
        S.LO.UW[1] := not Cardinal(P[1]);
        S.HI.UW[1] := not Cardinal(P[3]);
        S.LO.UW[3] := not Cardinal(P[5]);
        S.HI.UW[3] := not Cardinal(P[7]);
        if I.Sa = 17 then
        begin
          S.LO.UW[1] := Cardinal(P[1]);
          S.HI.UW[1] := Cardinal(P[3]);
          S.LO.UW[3] := Cardinal(P[5]);
          S.HI.UW[3] := Cardinal(P[7]);
        end;
        R.UW[0] := S.LO.UW[0];
        R.UW[1] := S.HI.UW[0];
        R.UW[2] := S.LO.UW[2];
        R.UW[3] := S.HI.UW[2];
      end;
    18:
      begin
        R.Lo := A.Lo and B.Lo;
        R.Hi := A.Hi and B.Hi;
      end;
    19:
      begin
        R.Lo := A.Lo xor B.Lo;
        R.Hi := A.Hi xor B.Hi;
      end;
    26:
      begin
        R.UH[0] := B.UH[2];
        R.UH[1] := B.UH[1];
        R.UH[2] := B.UH[0];
        R.UH[3] := B.UH[3];
        R.UH[4] := B.UH[6];
        R.UH[5] := B.UH[5];
        R.UH[6] := B.UH[4];
        R.UH[7] := B.UH[7];
      end;
    27:
      begin
        R.UH[0] := B.UH[3];
        R.UH[1] := B.UH[2];
        R.UH[2] := B.UH[1];
        R.UH[3] := B.UH[0];
        R.UH[4] := B.UH[7];
        R.UH[5] := B.UH[6];
        R.UH[6] := B.UH[5];
        R.UH[7] := B.UH[4];
      end;
    28:
      begin
        var P0 := Cardinal(Integer(A.SH[0]) * Integer(B.SH[0]));
        var P1 := Cardinal(Integer(A.SH[1]) * Integer(B.SH[1]));
        var P2 := Cardinal(Integer(A.SH[2]) * Integer(B.SH[2]));
        var P3 := Cardinal(Integer(A.SH[3]) * Integer(B.SH[3]));
        var P4 := Cardinal(Integer(A.SH[4]) * Integer(B.SH[4]));
        var P5 := Cardinal(Integer(A.SH[5]) * Integer(B.SH[5]));
        var P6 := Cardinal(Integer(A.SH[6]) * Integer(B.SH[6]));
        var P7 := Cardinal(Integer(A.SH[7]) * Integer(B.SH[7]));
        S.LO.Lo := UInt64(P0) or (UInt64(P1) shl 32);
        S.LO.Hi := UInt64(P4) or (UInt64(P5) shl 32);
        S.HI.Lo := UInt64(P2) or (UInt64(P3) shl 32);
        S.HI.Hi := UInt64(P6) or (UInt64(P7) shl 32);
        S.GPR[I.D].Lo := UInt64(P0) or (UInt64(P2) shl 32);
        S.GPR[I.D].Hi := UInt64(P4) or (UInt64(P6) shl 32);
        Exit(False);
      end;
    29:
      begin
        var D := Integer(B.SH[0]);
        for var K := 0 to 3 do
        begin
          var N := A.SW[K];
          if D = 0 then
          begin
            if N < 0 then
              S.LO.UW[K] := 1
            else
              S.LO.UW[K] := $FFFFFFFF;
            S.HI.UW[K] := Cardinal(N);
          end
          else if (N = Low(Integer)) and (D = -1) then
          begin
            S.LO.UW[K] := $80000000;
            S.HI.UW[K] := 0;
          end
          else
          begin
            S.LO.UW[K] := Cardinal(N div D);
            S.HI.UW[K] := Cardinal(N mod D);
          end;
        end;
        Exit(False);
      end;
    30:
      begin
        R.UW[0] := B.UW[2];
        R.UW[1] := B.UW[1];
        R.UW[2] := B.UW[0];
        R.UW[3] := B.UW[3];
      end;
    31:
      begin
        R.UW[0] := B.UW[1];
        R.UW[1] := B.UW[2];
        R.UW[2] := B.UW[0];
        R.UW[3] := B.UW[3];
      end;
  else
    Exit(Raise_(I, EEExcReserved));
  end;
  S.GPR[I.D] := R;
  Result := False;
end;

function TEECPU.OpMMI3(I: PEEInst): Boolean;
var
  R: TPS2Reg128;
begin
  var A := S.GPR[I.S];
  var B := S.GPR[I.T];
  case I.Sa of
    0:
      begin
        var Acc := (UInt64(S.HI.UW[0]) shl 32) or S.LO.UW[0];
        Acc := Add64(Acc, UInt64(A.UW[0]) * B.UW[0]);
        S.LO.Lo := SX32(Acc);
        S.HI.Lo := SX32(Acc shr 32);
        R.Lo := Acc;
        Acc := (UInt64(S.HI.UW[2]) shl 32) or S.LO.UW[2];
        Acc := Add64(Acc, UInt64(A.UW[2]) * B.UW[2]);
        S.LO.Hi := SX32(Acc);
        S.HI.Hi := SX32(Acc shr 32);
        R.Hi := Acc;
      end;
    3:
      begin
        R.Lo := SX32(Sar32(B.UW[0], A.UW[0] and 31));
        R.Hi := SX32(Sar32(B.UW[2], A.UW[2] and 31));
      end;
    8:
      begin
        S.HI := A;
        Exit(False);
      end;
    9:
      begin
        S.LO := A;
        Exit(False);
      end;
    10:
      for var K := 0 to 3 do
      begin
        R.UH[K * 2] := B.UH[K * 2];
        R.UH[K * 2 + 1] := A.UH[K * 2];
      end;
    12:
      begin
        var P := UInt64(A.UW[0]) * B.UW[0];
        S.LO.Lo := SX32(P);
        S.HI.Lo := SX32(P shr 32);
        R.Lo := P;
        P := UInt64(A.UW[2]) * B.UW[2];
        S.LO.Hi := SX32(P);
        S.HI.Hi := SX32(P shr 32);
        R.Hi := P;
      end;
    13:
      begin
        DivideUnsigned(A.UW[0], B.UW[0], S.LO.Lo, S.HI.Lo);
        DivideUnsigned(A.UW[2], B.UW[2], S.LO.Hi, S.HI.Hi);
        Exit(False);
      end;
    14:
      begin
        R.Lo := A.Hi;
        R.Hi := B.Hi;
      end;
    18:
      begin
        R.Lo := A.Lo or B.Lo;
        R.Hi := A.Hi or B.Hi;
      end;
    19:
      begin
        R.Lo := not (A.Lo or B.Lo);
        R.Hi := not (A.Hi or B.Hi);
      end;
    26:
      begin
        R.UH[0] := B.UH[0];
        R.UH[1] := B.UH[2];
        R.UH[2] := B.UH[1];
        R.UH[3] := B.UH[3];
        R.UH[4] := B.UH[4];
        R.UH[5] := B.UH[6];
        R.UH[6] := B.UH[5];
        R.UH[7] := B.UH[7];
      end;
    27:
      begin
        for var K := 0 to 3 do
          R.UH[K] := B.UH[0];
        for var K := 4 to 7 do
          R.UH[K] := B.UH[4];
      end;
    30:
      begin
        R.UW[0] := B.UW[0];
        R.UW[1] := B.UW[2];
        R.UW[2] := B.UW[1];
        R.UW[3] := B.UW[3];
      end;
  else
    Exit(Raise_(I, EEExcReserved));
  end;
  S.GPR[I.D] := R;
  Result := False;
end;

{ Decoder }

function Dest(R: Cardinal): TPS2RegIndex; inline;
begin
  if R = 0 then
    Result := 32
  else
    Result := R;
end;

// Fills I for the instruction Op at Address; True when it is a branch with a
// delay slot.
function TEECPU.Decode(Op, Address: Cardinal; var I: TEEInst): Boolean;
var
  H: Pointer;
begin
  I := Default(TEEInst);
  I.Op := Op;
  I.Addr := Address;
  var Rs := (Op shr 21) and 31;
  var Rt := (Op shr 16) and 31;
  var Rd := (Op shr 11) and 31;
  var Sa := (Op shr 6) and 31;
  I.S := Rs;
  I.T := Rt;
  I.D := Dest(Rd);
  I.Sa := Sa;
  I.Imm := SX16To32(Op and $FFFF);
  var Target := Add32(Address + 4, I.Imm shl 2);
  Result := False;
  H := @TEECPU.OpReserved;
  case Op shr 26 of
    $00:
      case Op and $3F of
        $00:
          if Op = 0 then
            H := @TEECPU.OpNOP
          else
            H := @TEECPU.OpSLL;
        $02:
          H := @TEECPU.OpSRL;
        $03:
          H := @TEECPU.OpSRA;
        $04:
          H := @TEECPU.OpSLLV;
        $06:
          H := @TEECPU.OpSRLV;
        $07:
          H := @TEECPU.OpSRAV;
        $08:
          begin
            H := @TEECPU.OpJR;
            Result := True;
          end;
        $09:
          begin
            H := @TEECPU.OpJALR;
            Result := True;
          end;
        $0A:
          H := @TEECPU.OpMOVZ;
        $0B:
          H := @TEECPU.OpMOVN;
        $0C:
          begin
            H := @TEECPU.OpSYSCALL;
            I.Flags := IFEnd;
          end;
        $0D:
          begin
            H := @TEECPU.OpBREAK;
            I.Flags := IFEnd;
          end;
        $0F:
          H := @TEECPU.OpNOP;
        $10:
          H := @TEECPU.OpMFHI;
        $11:
          H := @TEECPU.OpMTHI;
        $12:
          H := @TEECPU.OpMFLO;
        $13:
          H := @TEECPU.OpMTLO;
        $14:
          H := @TEECPU.OpDSLLV;
        $16:
          H := @TEECPU.OpDSRLV;
        $17:
          H := @TEECPU.OpDSRAV;
        $18:
          H := @TEECPU.OpMULT;
        $19:
          H := @TEECPU.OpMULTU;
        $1A:
          H := @TEECPU.OpDIV;
        $1B:
          H := @TEECPU.OpDIVU;
        $20:
          H := @TEECPU.OpADD;
        $21:
          H := @TEECPU.OpADDU;
        $22:
          H := @TEECPU.OpSUB;
        $23:
          H := @TEECPU.OpSUBU;
        $24:
          H := @TEECPU.OpAND;
        $25:
          H := @TEECPU.OpOR;
        $26:
          H := @TEECPU.OpXOR;
        $27:
          H := @TEECPU.OpNOR;
        $28:
          H := @TEECPU.OpMFSA;
        $29:
          H := @TEECPU.OpMTSA;
        $2A:
          H := @TEECPU.OpSLT;
        $2B:
          H := @TEECPU.OpSLTU;
        $2C:
          H := @TEECPU.OpDADD;
        $2D:
          H := @TEECPU.OpDADDU;
        $2E:
          H := @TEECPU.OpDSUB;
        $2F:
          H := @TEECPU.OpDSUBU;
        $30, $31, $32, $33, $34, $36:
          H := @TEECPU.OpTrapR;
        $38:
          H := @TEECPU.OpDSLL;
        $3A:
          H := @TEECPU.OpDSRL;
        $3B:
          H := @TEECPU.OpDSRA;
        $3C:
          begin
            H := @TEECPU.OpDSLL;
            I.Sa := Sa + 32;
          end;
        $3E:
          begin
            H := @TEECPU.OpDSRL;
            I.Sa := Sa + 32;
          end;
        $3F:
          begin
            H := @TEECPU.OpDSRA;
            I.Sa := Sa + 32;
          end;
      end;
    $01:
      begin
        I.Imm := Target;
        case Rt of
          $00:
            H := @TEECPU.OpBLTZ;
          $01:
            H := @TEECPU.OpBGEZ;
          $02:
            H := @TEECPU.OpBLTZL;
          $03:
            H := @TEECPU.OpBGEZL;
          $10:
            H := @TEECPU.OpBLTZAL;
          $11:
            H := @TEECPU.OpBGEZAL;
          $12:
            H := @TEECPU.OpBLTZALL;
          $13:
            H := @TEECPU.OpBGEZALL;
          $08..$0C, $0E:
            begin
              I.Imm := SX16To32(Op and $FFFF);
              H := @TEECPU.OpTrapI;
            end;
          $18:
            begin
              I.Imm := Op and $FFFF;
              H := @TEECPU.OpMTSAB;
            end;
          $19:
            begin
              I.Imm := Op and $FFFF;
              H := @TEECPU.OpMTSAH;
            end;
        end;
        Result := Rt in [$00..$03, $10..$13];
      end;
    $02:
      begin
        H := @TEECPU.OpJ;
        I.Imm := ((Address + 4) and $F0000000) or ((Op and $03FFFFFF) shl 2);
        Result := True;
      end;
    $03:
      begin
        H := @TEECPU.OpJAL;
        I.Imm := ((Address + 4) and $F0000000) or ((Op and $03FFFFFF) shl 2);
        Result := True;
      end;
    $04, $05, $06, $07, $14, $15, $16, $17:
      begin
        I.Imm := Target;
        Result := True;
        case Op shr 26 of
          $04:
            if (Rs = 0) and (Rt = 0) then
              H := @TEECPU.OpJ
            else
              H := @TEECPU.OpBEQ;
          $05:
            H := @TEECPU.OpBNE;
          $06:
            H := @TEECPU.OpBLEZ;
          $07:
            H := @TEECPU.OpBGTZ;
          $14:
            H := @TEECPU.OpBEQL;
          $15:
            H := @TEECPU.OpBNEL;
          $16:
            H := @TEECPU.OpBLEZL;
          $17:
            H := @TEECPU.OpBGTZL;
        end;
      end;
    $08:
      begin
        H := @TEECPU.OpADDI;
        I.T := Dest(Rt);
      end;
    $09:
      begin
        H := @TEECPU.OpADDIU;
        I.T := Dest(Rt);
      end;
    $0A:
      begin
        H := @TEECPU.OpSLTI;
        I.T := Dest(Rt);
      end;
    $0B:
      begin
        H := @TEECPU.OpSLTIU;
        I.T := Dest(Rt);
      end;
    $0C:
      begin
        H := @TEECPU.OpANDI;
        I.T := Dest(Rt);
        I.Imm := Op and $FFFF;
      end;
    $0D:
      begin
        H := @TEECPU.OpORI;
        I.T := Dest(Rt);
        I.Imm := Op and $FFFF;
      end;
    $0E:
      begin
        H := @TEECPU.OpXORI;
        I.T := Dest(Rt);
        I.Imm := Op and $FFFF;
      end;
    $0F:
      begin
        H := @TEECPU.OpLUI;
        I.T := Dest(Rt);
        I.Imm := (Op and $FFFF) shl 16;
      end;
    $10:
      case Rs of
        0:
          begin
            H := @TEECPU.OpCOP0;
            I.T := Dest(Rt);
          end;
        4:
          H := @TEECPU.OpCOP0;
        8:
          begin
            H := @TEECPU.OpBC0;
            I.Imm := Target;
            Result := True;
          end;
        16..31:
          case Op and $3F of
            $18:
              begin
                H := @TEECPU.OpERET;
                I.Flags := IFEnd;
              end;
            $38:
              H := @TEECPU.OpEI;
            $39:
              H := @TEECPU.OpDI;
          else
            H := @TEECPU.OpCOP0;
          end;
      end;
    $11:
      begin
        I.S := Rd;
        I.T := Rt;
        I.D := Sa;
        case Rs of
          0:
            begin
              H := @TEECPU.OpMFC1;
              I.T := Dest(Rt);
            end;
          2:
            begin
              H := @TEECPU.OpCFC1;
              I.T := Dest(Rt);
            end;
          4:
            H := @TEECPU.OpMTC1;
          6:
            H := @TEECPU.OpCTC1;
          8:
            begin
              H := @TEECPU.OpBC1;
              I.Imm := Target;
              Result := True;
            end;
          $10:
            case Op and $3F of
              $00:
                H := @TEECPU.OpFADD;
              $02:
                H := @TEECPU.OpFMUL;
              $06:
                H := @TEECPU.OpFMOV;
            else
              H := @TEECPU.OpFPU;
            end;
          $14:
            H := @TEECPU.OpFPU;
        end;
      end;
    $12:
      begin
        H := @TEECPU.OpCOP2;
        if (Rs = 1) or (Rs = 2) then
          I.T := Dest(Rt);
        if Rs = 8 then
        begin
          I.Imm := Target;
          Result := True;
        end;
      end;
    $18:
      begin
        H := @TEECPU.OpDADDI;
        I.T := Dest(Rt);
      end;
    $19:
      begin
        H := @TEECPU.OpDADDIU;
        I.T := Dest(Rt);
      end;
    $1A:
      begin
        H := @TEECPU.OpLDL;
        I.T := Dest(Rt);
      end;
    $1B:
      begin
        H := @TEECPU.OpLDR;
        I.T := Dest(Rt);
      end;
    $1C:
      begin
        H := @TEECPU.OpMMI;
        var K := -1;
        if FMMIKernels then
          K := EEMMIKernelIndex(Op);
        if K >= 0 then
        begin
          // (The kernel's index where the immediate would be.)
          H := @TEECPU.OpMMIKernel;
          I.Imm := Cardinal(K);
        end;
      end;
    $1E:
      begin
        H := @TEECPU.OpLQ;
        I.T := Dest(Rt);
      end;
    $1F:
      H := @TEECPU.OpSQ;
    $20, $21, $22, $23, $24, $25, $26, $27:
      begin
        I.T := Dest(Rt);
        case Op shr 26 of
          $20:
            H := @TEECPU.OpLB;
          $21:
            H := @TEECPU.OpLH;
          $22:
            H := @TEECPU.OpLWL;
          $23:
            H := @TEECPU.OpLW;
          $24:
            H := @TEECPU.OpLBU;
          $25:
            H := @TEECPU.OpLHU;
          $26:
            H := @TEECPU.OpLWR;
          $27:
            H := @TEECPU.OpLWU;
        end;
      end;
    $28:
      H := @TEECPU.OpSB;
    $29:
      H := @TEECPU.OpSH;
    $2A:
      H := @TEECPU.OpSWL;
    $2B:
      H := @TEECPU.OpSW;
    $2C:
      H := @TEECPU.OpSDL;
    $2D:
      H := @TEECPU.OpSDR;
    $2E:
      H := @TEECPU.OpSWR;
    $2F:
      H := @TEECPU.OpNOP;
    $31:
      H := @TEECPU.OpLWC1;
    $33:
      H := @TEECPU.OpNOP;
    $36:
      H := @TEECPU.OpLQC2;
    $37:
      begin
        H := @TEECPU.OpLD;
        I.T := Dest(Rt);
      end;
    $39:
      H := @TEECPU.OpSWC1;
    $3B:
      begin
        H := @TEECPU.OpTrapHLE;
        I.Flags := IFEnd;
      end;
    $3E:
      H := @TEECPU.OpSQC2;
    $3F:
      H := @TEECPU.OpSD;
  end;
  // MMI writers of rd.
  if (Op shr 26) = $1C then
    I.D := Dest(Rd);
  I.Handler := H;
  if Result then
  begin
    I.Flags := I.Flags or IFBranch;
    case Op shr 26 of
      $14..$17:
        I.Flags := I.Flags or IFLikely;
      $01:
        if (Rt and 2) <> 0 then
          I.Flags := I.Flags or IFLikely;
      $10..$12:
        if (Op and $20000) <> 0 then
          I.Flags := I.Flags or IFLikely;
    end;
  end;
end;

{ Blocks }

procedure TEECPU.ClearBlocks;
begin
  // The blocks' code goes too: now, or once the code running returns.
  if FJit <> nil then
    if FInJit then
      FJitResetPending := True
    else
    begin
      FJit.Reset;
      FJitChainDispatch := nil;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      if FJitFloatPlans <> nil then
        FJitFloatPlans.Clear;
      if FJitMappedPlans <> nil then
        FJitMappedPlans.Clear;
{$ENDIF}
      Inc(FJitResets);
    end;
  if FJitCarriedPages <> nil then
    FJitCarriedPages.Clear;
  FillChar(FBlockHead, SizeOf(FBlockHead), 0);
  FBlockCount := 0;
  FInstChunk := 0;
  FInstUsed := 0;
  FCodeChunk := 0;
  FCodeUsed := 0;
  Inc(FBlockGen);
end;

procedure TEECPU.InvalidateBlocks;
begin
  ClearBlocks;
end;

function TEECPU.FindBlock(PC: Cardinal): PEEBlock;
begin
  Result := FBlockHead[(PC shr 2) and (BlockBuckets - 1)];
  while (Result <> nil) and (Result.PC <> PC) do
    Result := Result.Next;
  if (Result <> nil) and ((Result.GenPtr^ <> Result.Gen) or (Result.GenPtr2^ <> Result.Gen2)) and
    not BlockValid(Result) then
  begin
    Result.PC := 1;
    Result := nil;
  end;
end;

function TEECPU.BlockValid(B: PEEBlock): Boolean;
begin
  var Address := B.PC;
  for var K := 0 to B.Count - 1 do
  begin
    var P := FReadMap[Address shr 12];
    if (P = nil) or (PCardinal(P + (Address and $FFF))^ <> B.Code[K]) then
      Exit(False);
    Inc(Address, 4);
  end;
  B.Gen := B.GenPtr^;
  B.Gen2 := B.GenPtr2^;
  Result := True;
end;

function TEECPU.BuildBlock(PC: Cardinal): PEEBlock;
begin
  Result := nil;
  if FInstUsed + MaxBlockInsts + 2 > InstChunkSize then
  begin
    Inc(FInstChunk);
    FInstUsed := 0;
  end;
  if FCodeUsed + MaxBlockInsts + 2 > InstChunkSize then
  begin
    Inc(FCodeChunk);
    FCodeUsed := 0;
  end;
  if (FBlockCount >= MaxBlocks) or (FInstChunk >= MaxInstChunks) or (FCodeChunk >= MaxInstChunks) then
    ClearBlocks;
  if FInstChunk >= Length(FInstChunks) then
  begin
    SetLength(FInstChunks, FInstChunk + 1);
    SetLength(FInstChunks[FInstChunk], InstChunkSize);
  end;
  if FCodeChunk >= Length(FCodeChunks) then
  begin
    SetLength(FCodeChunks, FCodeChunk + 1);
    SetLength(FCodeChunks[FCodeChunk], InstChunkSize);
  end;
  var Chunk := FBlockCount div BlockChunkSize;
  if Chunk >= Length(FBlockChunks) then
  begin
    SetLength(FBlockChunks, Chunk + 1);
    SetLength(FBlockChunks[Chunk], BlockChunkSize);
  end;
  var B: PEEBlock := @FBlockChunks[Chunk][FBlockCount mod BlockChunkSize];
  var Insts: PEEInst := @FInstChunks[FInstChunk][FInstUsed];
  var Code: PCardinal := @FCodeChunks[FCodeChunk][FCodeUsed];
  var Count := 0;
  var Address := PC;
  var Slot := False;
  while True do
  begin
    var Page := FReadMap[Address shr 12];
    if Page = nil then
    begin
      if Slot then
      begin
        // The delay slot cannot be fetched: it raises the fetch exception.
        Insts[Count] := Default(TEEInst);
        Insts[Count].Handler := @TEECPU.OpFetchFault;
        Insts[Count].Addr := Address;
        Insts[Count].Flags := IFSlot;
        Code[Count] := 0;
        Inc(Count);
      end;
      Break;
    end;
    var Op := PCardinal(Page + (Address and $FFF))^;
    var Branch := Decode(Op, Address, Insts[Count]);
    if Slot then
      Insts[Count].Flags := Insts[Count].Flags or IFSlot;
    Code[Count] := Op;
    Inc(Count);
    Inc(Address, 4);
    // A non-likely branch in a delay slot takes the next instruction as its
    // own delay slot, then the last taken branch wins (R5900 behavior).
    // (ps2autotests: so for BC1T in a BC1T slot; BEQ in a BEQ slot is classic.)
    if Slot and Branch and ((Insts[Count - 1].Flags and IFLikely) = 0) and ((Op shr 26) in [$10..$12]) and
      (Count < MaxBlockInsts) then
      Continue;
    if Slot or ((Insts[Count - 1].Flags and IFEnd) <> 0) then
      Break;
    // CTC2 always ends execution here. A full-block native exit can
    // then use the normal deadline and generation checks to continue.
    if ((Op shr 21) = $246) and (Insts[Count - 1].Handler = @TEECPU.OpCOP2) then
      Break;
    Slot := Branch;
    if Slot then
      Continue;
    if (Count >= MaxBlockInsts) or ((Address and $FFF) = 0) then
      Break;
  end;
  if Count = 0 then
    Exit;
  Inc(FBlockCount);
  Inc(FInstUsed, Count);
  Inc(FCodeUsed, Count);
  Inc(FBlocksBuilt);
  B.PC := PC;
  B.Count := Count;
  B.Insts := Insts;
  B.Code := Code;
  B.GenPtr := FGenMap[PC shr 12];
  var Last := PC + Cardinal(Count - 1) * 4;
  B.GenPtr2 := FGenMap[Last shr 12];
  B.Gen := B.GenPtr^;
  B.Gen2 := B.GenPtr2^;
  B.Link[0] := nil;
  B.Link[1] := nil;
  B.Native := nil;
  B.NativeInner := nil;
  B.NativeCarried := nil;
  B.CarriedKey := 0;
  B.Chain[0] := nil;
  B.Chain[1] := nil;
  FillChar(B.ChainExits, SizeOf(B.ChainExits), 0);
  B.Heat := 0;
  FindPoll(B);
  FindCountdown(B);
  FindPrefixScan(B);
  B.Spin := (Count >= 2) and (Code[Count - 1] = 0) and ((Code[Count - 2] and $FFFF0000) = $10000000) and
    (Add32(PC + Cardinal(Count - 2) * 4 + 4, SX16To32(Code[Count - 2] and $FFFF) shl 2) = PC);
  for var K := 0 to Count - 3 do
    if Code[K] <> 0 then
      B.Spin := False;
  var Bucket := (PC shr 2) and (BlockBuckets - 1);
  B.Next := FBlockHead[Bucket];
  FBlockHead[Bucket] := B;
  Result := B;
end;

function TEECPU.Execute(Insts: PEEInst; Count: Integer; out Next: Cardinal): Integer;
var
  I: PEEInst;
begin
  Result := 0;
  FBranchTaken := False;
  FStop := 0;
  I := Insts;
  while Result < Count do
  begin
    if TEEHandler(I.Handler)(Self, I) then
    begin
      Inc(Result);
      case FStop of
        StopPC:
          Next := S.PC;
        StopSkip:
          Next := I.Addr + 8;
      else
        if ((I.Flags and IFSlot) <> 0) and FBranchTaken then
          Next := FBranchTarget
        else
          Next := I.Addr + 4;
      end;
      FStop := 0;
      Exit;
    end;
    Inc(Result);
    Inc(I);
  end;
  Dec(I);
  if FBranchTaken then
    Next := FBranchTarget
  else
    Next := I.Addr + 4;
end;

procedure TEECPU.Run;
begin
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  // Keep the EE rounding mode local to this thread. The RTL setter
  // also updates DefaultMXCSR, which other workers may inherit.
  const ModeMask: Cardinal = $7F80;
  const ControlMask: Cardinal = $FFC0;
  var Saved := ReadHostMXCSR;
  WriteHostMXCSR((Saved or ModeMask) and ControlMask);
{$ELSE}
  var SavedMask: TArithmeticExceptionMask := GetExceptionMask;
  var SavedRound: TRoundingMode := GetRoundMode;
  SetExceptionMask(exAllArithmeticExceptions);
  SetRoundMode(rmTruncate);
{$ENDIF}
  FCop2.RunStarts;
  try
    RunBlocks;
  finally
    FCop2.RunEnds;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    WriteHostMXCSR((ReadHostMXCSR and (ControlMask and not ModeMask)) or (Saved and ModeMask));
{$ELSE}
    ClearExceptions(False);
    SetExceptionMask(SavedMask);
    SetRoundMode(SavedRound);
{$ENDIF}
  end;
end;

// EE blocks as generated code (HW.JIT, TEECPU.UseJit).
//
// A block's code does what Execute does with its instructions, one after the
// other: the common ones written out as host instructions that do exactly what
// their handlers do (the fast path of a load or store, its handler for the
// rest), the others a call to their handler (Self, the instruction). A handler
// that stops the block (True) leaves through JitStop, which sets the PC as
// Execute's ending does; after the last instruction the PC follows the branch
// state. After its last instruction a block goes on into the next block's
// code (JitEmitChain) where RunBlocks would run it next: the time counted,
// no deadline, interrupt, exit or reset due, the next block compiled, valid
// and not a spin or a polling block (RunBlocks's to pass over); else back to RunBlocks. The code
// returns the instructions its last block ran (0 after a chain's check), as
// Execute, the last block in FJitLast (set as it leaves). Code is made for a block
// when it has run JitHeat times, and dropped with the blocks (ClearBlocks,
// also when the writer is full); a reset asked for while code runs waits for
// it to return.

const
  EEJitBufferSize = 64 * 1024 * 1024;

type
  TEEJitOffsets = record
    GPR, Hi, Lo, PC, BranchTaken, BranchTarget, Stop, ReadMap, WriteMap, GenMap, FPR, FCR31: Integer;
    Now, Deadline, Executed, IntPending, ExitRequest, JitFull, JitResetPending, WatchPtr, BlockProfile, History, HistoryPos, JitLast: Integer;
    // TEEBlock's.
    BPC, BGenPtr, BGenPtr2, BGen, BGen2, BInner, BCarried, BCarriedKey: Integer;
    // IntPending, ExitRequest, JitFull and JitResetPending are four bytes in
    // a row (one look at all of them).
    Attention: Boolean;
  end;

var
  EEJitOff: TEEJitOffsets;

procedure EEJitWorkOutOffsets;
begin
  var O := Default(TEEJitOffsets);
  O.GPR := Integer(NativeUInt(@TEECPU(nil).S.GPR[0]));
  O.HI := Integer(NativeUInt(@TEECPU(nil).S.HI));
  O.LO := Integer(NativeUInt(@TEECPU(nil).S.LO));
  O.PC := Integer(NativeUInt(@TEECPU(nil).S.PC));
  O.BranchTaken := Integer(NativeUInt(@TEECPU(nil).FBranchTaken));
  O.BranchTarget := Integer(NativeUInt(@TEECPU(nil).FBranchTarget));
  O.Stop := Integer(NativeUInt(@TEECPU(nil).FStop));
  O.ReadMap := Integer(NativeUInt(@TEECPU(nil).FReadMap));
  O.WriteMap := Integer(NativeUInt(@TEECPU(nil).FWriteMap));
  O.GenMap := Integer(NativeUInt(@TEECPU(nil).FGenMap));
  O.FPR := Integer(NativeUInt(@TEECPU(nil).S.FPR[0]));
  O.FCR31 := Integer(NativeUInt(@TEECPU(nil).S.FCR31));
  O.Now := Integer(NativeUInt(@TEECPU(nil).Now));
  O.Deadline := Integer(NativeUInt(@TEECPU(nil).Deadline));
  O.Executed := Integer(NativeUInt(@TEECPU(nil).InstructionsExecuted));
  O.IntPending := Integer(NativeUInt(@TEECPU(nil).FIntPending));
  O.ExitRequest := Integer(NativeUInt(@TEECPU(nil).FExitRequest));
  O.JitFull := Integer(NativeUInt(@TEECPU(nil).FJitFull));
  O.JitResetPending := Integer(NativeUInt(@TEECPU(nil).FJitResetPending));
  O.WatchPtr := Integer(NativeUInt(@TEECPU(nil).WatchPtr));
  O.BlockProfile := Integer(NativeUInt(@TEECPU(nil).BlockProfile));
  O.History := Integer(NativeUInt(@TEECPU(nil).PCHistory));
  O.HistoryPos := Integer(NativeUInt(@TEECPU(nil).PCHistoryPos));
  O.JitLast := Integer(NativeUInt(@TEECPU(nil).FJitLast));
  O.BPC := Integer(NativeUInt(@PEEBlock(nil).PC));
  O.BGenPtr := Integer(NativeUInt(@PEEBlock(nil).GenPtr));
  O.BGenPtr2 := Integer(NativeUInt(@PEEBlock(nil).GenPtr2));
  O.BGen := Integer(NativeUInt(@PEEBlock(nil).Gen));
  O.BGen2 := Integer(NativeUInt(@PEEBlock(nil).Gen2));
  O.BInner := Integer(NativeUInt(@PEEBlock(nil).NativeInner));
  O.BCarried := Integer(NativeUInt(@PEEBlock(nil).NativeCarried));
  O.BCarriedKey := Integer(NativeUInt(@PEEBlock(nil).CarriedKey));
  O.Attention := (O.ExitRequest = O.IntPending + 1) and (O.JitFull = O.IntPending + 2) and
    (O.JitResetPending = O.IntPending + 3);
  EEJitOff := O;
end;

// A handler stopped the block at I (Execute's ending: the PC by FStop).
procedure TEECPU.JitStop(I: PEEInst);
begin
  case FStop of
    StopPC:
      ;
    StopSkip:
      S.PC := I.Addr + 8;
  else
    if ((I.Flags and IFSlot) <> 0) and FBranchTaken then
      S.PC := FBranchTarget
    else
      S.PC := I.Addr + 4;
  end;
  FStop := 0;
end;

function TEECPU.JitRegisterAccess(I: PEEInst; out A, B, Dest: Integer; Extended: Boolean): Boolean;
begin
  A := -1;
  B := -1;
  Dest := -1;
  if (I.Flags and (IFSlot or IFBranch or IFEnd or IFLikely)) <> 0 then
    Exit(False);
  var H := I.Handler;
  Result := True;
  if H = @TEECPU.OpNOP then
    Exit;
  if (H = @TEECPU.OpSLL) or (H = @TEECPU.OpSRL) or (H = @TEECPU.OpSRA) or
    (H = @TEECPU.OpDSLL) or (H = @TEECPU.OpDSRL) or (H = @TEECPU.OpDSRA) then
  begin
    A := I.T;
    Dest := I.D;
  end
  else if (H = @TEECPU.OpADDU) or (H = @TEECPU.OpSUBU) or (H = @TEECPU.OpDADDU) or
    (H = @TEECPU.OpDSUBU) or (H = @TEECPU.OpAND) or (H = @TEECPU.OpOR) or
    (H = @TEECPU.OpXOR) or (H = @TEECPU.OpNOR) or (H = @TEECPU.OpSLT) or
    (H = @TEECPU.OpSLTU) or (H = @TEECPU.OpMOVZ) or (H = @TEECPU.OpMOVN) then
  begin
    A := I.S;
    B := I.T;
    Dest := I.D;
  end
  else if (H = @TEECPU.OpADDIU) or (H = @TEECPU.OpDADDIU) or (H = @TEECPU.OpANDI) or
    (H = @TEECPU.OpORI) or (H = @TEECPU.OpXORI) or (H = @TEECPU.OpSLTI) or (H = @TEECPU.OpSLTIU) or
    (H = @TEECPU.OpLW) or (H = @TEECPU.OpLWU) or (H = @TEECPU.OpLD) or
    (H = @TEECPU.OpLB) or (H = @TEECPU.OpLBU) or (H = @TEECPU.OpLH) or
    (H = @TEECPU.OpLHU) or (H = @TEECPU.OpLQ) then
  begin
    A := I.S;
    Dest := I.T;
  end
  else if H = @TEECPU.OpLUI then
    Dest := I.T
  else if (H = @TEECPU.OpMFHI) or (H = @TEECPU.OpMFLO) then
    Dest := I.D
  else if (H = @TEECPU.OpSW) or (H = @TEECPU.OpSD) or (H = @TEECPU.OpSB) or
    (H = @TEECPU.OpSH) or (H = @TEECPU.OpSQ) then
  begin
    A := I.S;
    B := I.T;
  end
  else if (H = @TEECPU.OpLWC1) or (H = @TEECPU.OpSWC1) then
    A := I.S
  else if Extended then
  begin
    if (H = @TEECPU.OpSLLV) or (H = @TEECPU.OpSRLV) or (H = @TEECPU.OpSRAV) or
      (H = @TEECPU.OpDSLLV) or (H = @TEECPU.OpDSRLV) or (H = @TEECPU.OpDSRAV) or
      (H = @TEECPU.OpADD) or (H = @TEECPU.OpSUB) then
    begin
      A := I.S;
      B := I.T;
      Dest := I.D;
    end
    else if H = @TEECPU.OpADDI then
    begin
      A := I.S;
      Dest := I.T;
    end
    else if H = @TEECPU.OpMFC1 then
      Dest := I.T
    else if H = @TEECPU.OpMTC1 then
      A := I.T
    else if (H = @TEECPU.OpFMOV) or (H = @TEECPU.OpFADD) or (H = @TEECPU.OpFMUL) then
      Exit(True)
    else if H = @TEECPU.OpFPU then
    begin
      // These decoded operations touch only FPR, ACC and FCR, and cannot
      // leave the block. Reserved operations still end a retained run.
      var Format := (I.Op shr 21) and 31;
      var Fn := I.Op and 63;
      Result := ((Format = $14) and (Fn = $20)) or
        ((Format = $10) and (Fn in [$00..$07, $16, $18..$1A, $1C..$1F, $24, $28, $29, $30, $32, $34, $36]));
    end
    else
      Result := False;
  end
  else
    Result := False;
end;

// A whole scalar block may keep the same low GPR halves as its neighbours.
// Likely branches and instructions with an unsupported observation stay on
// the ordinary entry, including their established region optimizations.
function TEECPU.JitCarriedAccess(I: PEEInst; out A, B, Dest: Integer): Boolean;
begin
  A := -1;
  B := -1;
  Dest := -1;
  if I.Flags = IFBranch then
  begin
    var H := I.Handler;
    if (H = @TEECPU.OpBEQ) or (H = @TEECPU.OpBNE) then
    begin
      A := I.S;
      B := I.T;
    end
    else if (H = @TEECPU.OpBLEZ) or (H = @TEECPU.OpBGTZ) or (H = @TEECPU.OpBLTZ) or (H = @TEECPU.OpBGEZ) or (H = @TEECPU.OpJR) then
      A := I.S
    else if H = @TEECPU.OpJALR then
    begin
      A := I.S;
      Dest := I.D;
    end
    else if H = @TEECPU.OpJAL then
      Dest := 31
    else if H <> @TEECPU.OpJ then
      Exit(False);
    Exit(True);
  end;
  if (I.Flags and not IFSlot) <> 0 then
    Exit(False);
  if (I.Op shr 26) in [$10, $11, $12, $31, $39] then
    Exit(False);
  var Inst := I^;
  Inst.Flags := 0;
  Result := JitRegisterAccess(@Inst, A, B, Dest, True);
end;

// A page keeps a deterministic assignment of callee-saved registers until
// the block cache is reset. Weight local loops when choosing their live GPRs.
function TEECPU.JitCarriedPageKey(PC: Cardinal): Cardinal;
begin
  var Page := PC shr 12;
  if Page = EEPageCount - 1 then
    Exit(0);
  if FJitCarriedPages = nil then
    FJitCarriedPages := TDictionary<Cardinal, TEECarriedPage>.Create;
  var Info := Default(TEECarriedPage);
  var WordIndex := (PC and $FFF) shr 2;
  if FJitCarriedPages.TryGetValue(Page, Info) then
  begin
    if (Info.LoopWords[WordIndex shr 5] and (Cardinal(1) shl (WordIndex and 31))) <> 0 then
      Exit(Info.Key);
    Exit(0);
  end;
  Result := 0;
  var Code := FReadMap[Page];
  if Code = nil then
    Exit;
  var Base := Page shl 12;
  var LoopDelta: array[0..1024] of Integer;
  FillChar(LoopDelta, SizeOf(LoopDelta), 0);
  var Loops := 0;
  var Inst: TEEInst;
  for var K := 0 to 1022 do
  begin
    var Op := PCardinal(Code + K * 4)^;
    var Major := Op shr 26;
    if not ((Major in [2, 4..7]) or ((Major = 1) and (((Op shr 16) and 31) in [0, 1]))) then
      Continue;
    Decode(Op, Base + Cardinal(K) * 4, Inst);
    if (Inst.Imm < Base) or (Inst.Imm > Inst.Addr) then
      Continue;
    Inc(LoopDelta[(Inst.Imm - Base) div 4]);
    Dec(LoopDelta[K + 2]);
    Inc(Loops);
  end;
  if Loops > 0 then
  begin
    var Counts: array[0..31] of Integer;
    FillChar(Counts, SizeOf(Counts), 0);
    var Weight := 0;
    for var K := 0 to 1023 do
    begin
      Inc(Weight, LoopDelta[K]);
      if Weight > 0 then
        Info.LoopWords[K shr 5] := Info.LoopWords[K shr 5] or (Cardinal(1) shl (K and 31));
      Decode(PCardinal(Code + K * 4)^, Base + Cardinal(K) * 4, Inst);
      var A, B, D: Integer;
      if not JitCarriedAccess(@Inst, A, B, D) then
        Continue;
      var W := 1 + Min(Weight, 4) * 4;
      for var R in [A, B, D] do
        if (R > 0) and (R < 32) then
          Inc(Counts[R], W);
    end;
    for var K := 0 to 3 do
    begin
      var Best := 0;
      for var R := 1 to 31 do
        if Counts[R] > Counts[Best] then
          Best := R;
      if (Best = 0) or (Counts[Best] < 8) then
        Break;
      Result := Result or (Cardinal(Best) shl (K * 5));
      Counts[Best] := 0;
    end;
  end;
  Info.Key := Result;
  FJitCarriedPages.Add(Page, Info);
  // An isolated short block outside a local loop often pays every home
  // transfer. Leave its established local allocation in place.
  if (Info.LoopWords[WordIndex shr 5] and (Cardinal(1) shl (WordIndex and 31))) = 0 then
    Result := 0;
end;

function TEECPU.JitCarriedRegisters(B: PEEBlock; out Registers: TEEJitRegisters; out Kept: Cardinal): Cardinal;
begin
  Result := 0;
  Registers := Default(TEEJitRegisters);
  Kept := 0;
  if FJitDiagnostics or (B.Count < 2) or B.Spin or B.Poll or (B.CountKind <> 0)
    or ((B.PC shr 12) <> (B.Insts[B.Count - 1].Addr shr 12)) then
    Exit;
  var Used: Cardinal := 0;
  for var K := 0 to B.Count - 1 do
  begin
    var A, C, D: Integer;
    if not JitCarriedAccess(B.Insts + K, A, C, D) then
      Exit;
    for var R in [A, C, D] do
      if (R > 0) and (R < 32) then
        Used := Used or (Cardinal(1) shl R);
  end;
  var Key := JitCarriedPageKey(B.PC);
  for var Host := jrS0 to jrS3 do
  begin
    var Reg := Integer((Key shr ((Ord(Host) - Ord(jrS0)) * 5)) and 31);
    if Reg = 0 then
      Break;
    Registers[Reg] := Host;
    Kept := Kept or (Cardinal(1) shl Reg);
  end;
  if (Kept and Used) = 0 then
  begin
    Registers := Default(TEEJitRegisters);
    Kept := 0;
    Exit;
  end;
  Result := Key;
end;

// Only the low half is kept. The high half of each 128-bit GPR stays in its
// original home, including both halves of quadword accesses.
procedure EEJitTransferRegisters(J: TJitAsm; const Registers: TEEJitRegisters; Mask: Cardinal; Load: Boolean);
begin
  for var R := 1 to 31 do
    if (Registers[R] <> jrSelf) and ((Mask and (Cardinal(1) shl R)) <> 0) then
    begin
      var Home := JMem(jrSelf, EEJitOff.GPR + R * SizeOf(TPS2Reg128));
      if Load then
        J.Move(jw64, JReg(Registers[R]), Home)
      else
        J.Move(jw64, Home, JReg(Registers[R]));
    end;
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
// A wave reads both inputs before any destination changes. Every RAW, WAR
// and WAW relation is retained, while independent operations can share a lane.
function MakeArchitecturalFloatWaves(const Terms: TEEFloatTerms): TEEFloatWaves;
begin
  Result := nil;
  var Done: array of Boolean;
  SetLength(Done, Length(Terms));
  var Remaining := Length(Terms);
  while Remaining > 0 do
  begin
    var Groups: array[0..1, 0..7] of Integer;
    var Counts: array[0..1] of Integer;
    Counts[0] := 0;
    Counts[1] := 0;
    for var I := 0 to High(Terms) do
    begin
      if Done[I] then
        Continue;
      var T := Terms[I];
      var Kind := Ord(T.Op = 2);
      if Counts[Kind] = 8 then
        Continue;
      var Ready := True;
      for var K := 0 to I - 1 do
        if not Done[K] then
        begin
          var P := Terms[K];
          if (P.Dest = T.A) or (P.Dest = T.B) or (P.Dest = T.Dest)
            or (T.Dest = P.A) or (T.Dest = P.B) then
          begin
            Ready := False;
            Break;
          end;
        end;
      if Ready then
      begin
        Groups[Kind, Counts[Kind]] := I;
        Inc(Counts[Kind]);
      end;
    end;
    var Kind := Ord(Counts[1] > Counts[0]);
    var Wave := Default(TEEFloatWave);
    Wave.Multiply := Kind;
    for var L := 0 to Counts[Kind] - 1 do
    begin
      var I := Groups[Kind, L];
      var T := Terms[I];
      Done[I] := True;
      Dec(Remaining);
      Wave.SourceA[L] := T.A;
      Wave.SourceB[L] := T.B;
      if T.Op = 1 then
        Wave.Subtract[L] := $80000000;
      Wave.Active := Wave.Active or (Cardinal(1) shl L);
      if I = High(Terms) then
        Wave.Last := Cardinal(1) shl L;
      if T.Dest < 16 then
      begin
        Wave.LowMask := Wave.LowMask or (Cardinal(1) shl T.Dest);
        Wave.ToLow[T.Dest] := L;
      end
      else
      begin
        Wave.HighMask := Wave.HighMask or (Cardinal(1) shl (T.Dest - 16));
        Wave.ToHigh[T.Dest - 16] := L;
      end;
    end;
    if Wave.Active = 0 then
      raise Exception.Create('Empty dependency wave');
    Result := Result + [Wave];
  end;
end;

// Assign a new value to each guest write. Only a produced value's true
// consumers constrain its wave; the old register can have a different slot.
// At each wave all input slots are read before any dead slot is reused.
function MakeRenamedFloatWaves(const Terms: TEEFloatTerms): TEEFloatWaves;
var
  Current: array[0..31] of Integer;
  UseCounts, Slots: TArray<Integer>;
  Values: TEEFloatTerms;
  Done: TArray<Boolean>;
  Written, FreeSlots: Cardinal;

  procedure Consume(Value: Integer);
  begin
    Dec(UseCounts[Value]);
    if UseCounts[Value] = 0 then
      FreeSlots := FreeSlots or (Cardinal(1) shl Slots[Value]);
  end;

  function TakeSlot(Value: Integer): Integer;
  begin
    for var R := 0 to 31 do
      if (FreeSlots and (Cardinal(1) shl R)) <> 0 then
      begin
        FreeSlots := FreeSlots and not (Cardinal(1) shl R);
        Slots[Value] := R;
        Exit(R);
      end;
    Result := -1;
  end;

begin
  Result := nil;
  SetLength(Values, Length(Terms));
  SetLength(Done, Length(Terms));
  SetLength(UseCounts, 32 + Length(Terms));
  SetLength(Slots, Length(UseCounts));
  Written := 0;
  for var R := 0 to 31 do
  begin
    Current[R] := R;
    Slots[R] := R;
  end;
  for var I := 0 to High(Terms) do
  begin
    var T := Terms[I];
    var V := T;
    V.A := Current[T.A];
    V.B := Current[T.B];
    V.Dest := 32 + I;
    Values[I] := V;
    Inc(UseCounts[V.A]);
    Inc(UseCounts[V.B]);
    Current[T.Dest] := V.Dest;
    Written := Written or (Cardinal(1) shl T.Dest);
  end;
  // The final values are still live after the last arithmetic wave.
  for var R := 0 to 31 do
    if (Written and (Cardinal(1) shl R)) <> 0 then
      Inc(UseCounts[Current[R]]);
  FreeSlots := 0;
  for var R := 0 to 31 do
    if UseCounts[R] = 0 then
      FreeSlots := FreeSlots or (Cardinal(1) shl R);

  var Remaining := Length(Values);
  while Remaining > 0 do
  begin
    var Groups: array[0..1, 0..7] of Integer;
    var Counts: array[0..1] of Integer;
    Counts[0] := 0;
    Counts[1] := 0;
    for var I := 0 to High(Values) do
    begin
      if Done[I] then
        Continue;
      var V := Values[I];
      if ((V.A >= 32) and not Done[V.A - 32]) or ((V.B >= 32) and not Done[V.B - 32]) then
        Continue;
      var Kind := Ord(V.Op = 2);
      if Counts[Kind] = 8 then
        Continue;
      Groups[Kind, Counts[Kind]] := I;
      Inc(Counts[Kind]);
    end;
    var Kind := Ord(Counts[1] > Counts[0]);
    var Wave := Default(TEEFloatWave);
    Wave.Multiply := Kind;
    for var L := 0 to Counts[Kind] - 1 do
    begin
      var I := Groups[Kind, L];
      var V := Values[I];
      Wave.SourceA[L] := Slots[V.A];
      Wave.SourceB[L] := Slots[V.B];
      if V.Op = 1 then
        Wave.Subtract[L] := $80000000;
      Wave.Active := Wave.Active or (Cardinal(1) shl L);
      if I = High(Values) then
        Wave.Last := Cardinal(1) shl L;
      Consume(V.A);
      Consume(V.B);
      Done[I] := True;
      Dec(Remaining);
    end;
    if Wave.Active = 0 then
      Exit(nil);
    for var L := 0 to Counts[Kind] - 1 do
    begin
      var V := Values[Groups[Kind, L]];
      // Keep computing overwritten values for the original sticky flags.
      if UseCounts[V.Dest] = 0 then
        Continue;
      var R := TakeSlot(V.Dest);
      if R < 0 then
        Exit(nil);
      if R < 16 then
      begin
        Wave.LowMask := Wave.LowMask or (Cardinal(1) shl R);
        Wave.ToLow[R] := L;
      end
      else
      begin
        Wave.HighMask := Wave.HighMask or (Cardinal(1) shl (R - 16));
        Wave.ToHigh[R - 16] := L;
      end;
    end;
    Result := Result + [Wave];
  end;
  // A final descriptor maps only the written architectural registers back
  // from their allocated slots. Untouched registers stay in guest memory.
  var Output := Default(TEEFloatWave);
  Output.Multiply := 1;
  for var R := 0 to 31 do
    if (Written and (Cardinal(1) shl R)) <> 0 then
      if R < 16 then
      begin
        Output.SourceA[R] := Slots[Current[R]];
        Output.LowMask := Output.LowMask or (Cardinal(1) shl R);
      end
      else
      begin
        Output.SourceB[R - 16] := Slots[Current[R]];
        Output.HighMask := Output.HighMask or (Cardinal(1) shl (R - 16));
      end;
  Result := Result + [Output];
end;

function MakeFloatWaves(const Terms: TEEFloatTerms): TEEFloatWaves;
begin
  Result := MakeArchitecturalFloatWaves(Terms);
  var Renamed := MakeRenamedFloatWaves(Terms);
  // Keep the original direct commit when renaming does not remove a wave.
  if (Renamed <> nil) and (Length(Renamed) - 1 < Length(Result)) then
    for var Wave in Renamed do
      if Wave.Active >= 7 then
        Exit(Renamed);
  Result := Result + [Default(TEEFloatWave)];
end;

type
  TEEFloatCache = packed record
    Input, Output: array[0..31] of Cardinal;
    InputFCR, OutputFCR, InputMask, WrittenMask: Cardinal;
    Booth, Valid: Byte;
    Reserved: Word;
    Misses, Cooldown, MissLimit, PauseLimit, HitLimit, HitPause: Cardinal;
  end;
  PEEFloatCache = ^TEEFloatCache;

// Keep the cache in a separate record after the immutable arithmetic and
// output descriptors. It shares their arena lifetime, never guest state.
function PrepareFloatCache(var Waves: TEEFloatWaves; const Terms: TEEFloatTerms): Integer;
begin
  Result := Length(Waves) - 1;
  if (Length(Terms) < 8) or (Result < 4) or (SizeOf(TEEFloatCache) > SizeOf(TEEFloatWave)) then
    Exit;
  SetLength(Waves, Result + 2);
  Waves[Result].Subtract[2] := 1;
  Waves[Result + 1] := Default(TEEFloatWave);
  var Cache := PEEFloatCache(@Waves[Result + 1]);
  Cache.MissLimit := 16;
  Cache.PauseLimit := 256;
  for var T in Terms do
  begin
    Cache.InputMask := Cache.InputMask or (((Cardinal(1) shl T.A) or (Cardinal(1) shl T.B)) and not Cache.WrittenMask);
    Cache.WrittenMask := Cache.WrittenMask or (Cardinal(1) shl T.Dest);
  end;
end;

const
  WaveSign: Cardinal = $80000000;
  WaveAbs: Cardinal = $7FFFFFFF;
  WaveMantissa: Cardinal = $007FFFFF;
  WaveHidden: Cardinal = $00800000;
  Wave255: Cardinal = 255;
  Wave127: Cardinal = 127;
  Wave5: Cardinal = 5;
  WaveOdd: Cardinal = $AAAA;
  WaveAlign: Cardinal = $FFFFFFFC;
  Wave23: UInt64 = 23;

// Both arithmetic kernels use integer mantissas. The full FPR file stays in
// zmm30/zmm31 for the complete region; no scalar operand marshal or host FP.
procedure RunFloatWaves(FPR, FCR: PCardinal; Waves: PEEFloatWave; Count: Integer);
asm
        .NOFRAME
        vmovdqu32 zmm30, [rcx]
        vmovdqu32 zmm31, [rcx + 64]
        mov     r10d, [rdx]
        // The last descriptor marks whether a cache record follows it.
        imul    eax, r9d, 340
        lea     r11, [r8 + rax]
        cmp     dword ptr [r11 + 136], 0
        je      @@NoCache
        add     r11, 340
        cmp     dword ptr [r11 + 280], 0
        je      @@Lookup
        dec     dword ptr [r11 + 280]
        jmp     @@NoCache
@@Lookup:
        cmp     byte ptr [r11 + 273], 0
        je      @@Miss
        cmp     r10d, [r11 + 256]
        jne     @@Miss
        mov     al, [rip + PS2MulLostBit]
        cmp     al, [r11 + 272]
        jne     @@Miss
        vpcmpd  k1, zmm30, [r11], 4
        kmovw   eax, k1
        test    dword ptr [r11 + 264], eax
        jnz     @@Miss
        vpcmpd  k1, zmm31, [r11 + 64], 4
        kmovw   eax, k1
        shl     eax, 16
        test    dword ptr [r11 + 264], eax
        jnz     @@Miss
        // Only the written architectural registers are affected by a hit.
        // Other FPRs may differ from the previous invocation.
        mov     dword ptr [r11 + 276], 0
        mov     eax, [r11 + 292]
        test    eax, eax
        jz      @@HitReady
        mov     [r11 + 284], eax
        mov     eax, [r11 + 296]
        mov     [r11 + 288], eax
        mov     dword ptr [r11 + 292], 0
@@HitReady:
        vmovdqu32 zmm0, [r11 + 128]
        kmovw   k1, [r11 + 268]
        vpmovm2d zmm4, k1
        vpternlogd zmm30, zmm4, zmm0, $B8
        vmovdqu32 [rcx], zmm30
        vmovdqu32 zmm0, [r11 + 192]
        kmovw   k1, [r11 + 270]
        vpmovm2d zmm4, k1
        vpternlogd zmm31, zmm4, zmm0, $B8
        vmovdqu32 [rcx + 64], zmm31
        mov     eax, [r11 + 260]
        mov     [rdx], eax
        vzeroupper
        ret
@@Miss:
        mov     byte ptr [r11 + 273], 0
        inc     dword ptr [r11 + 276]
        mov     eax, [r11 + 284]
        cmp     dword ptr [r11 + 276], eax
        jb      @@SaveKey
        // A nonrepeating path samples again later without paying for key
        // copies or comparisons on every call in the meantime.
        mov     dword ptr [r11 + 276], 0
        mov     eax, [r11 + 288]
        mov     [r11 + 280], eax
        jmp     @@NoCache
@@SaveKey:
        vmovdqu32 [r11], zmm30
        vmovdqu32 [r11 + 64], zmm31
        mov     [r11 + 256], r10d
        mov     al, [rip + PS2MulLostBit]
        mov     [r11 + 272], al
        jmp     @@Compute
@@NoCache:
        xor     r11d, r11d
@@Compute:
        and     r10d, not (FCROverflow or FCRUnderflow)
        vpbroadcastd zmm26, [rip + WaveSign]
        vpbroadcastd zmm27, [rip + WaveAbs]
        vpbroadcastd zmm28, [rip + WaveMantissa]
        vpxord  zmm29, zmm29, zmm29
@@Next:
        vmovdqu32 zmm0, [r8]
        vpermi2d zmm0, zmm30, zmm31
        vmovdqu32 zmm1, [r8 + 64]
        vpermi2d zmm1, zmm30, zmm31
        cmp     dword ptr [r8 + 336], 0
        jne     @@Multiply
        vpxord  zmm1, zmm1, [r8 + 128]
        // Exponent-zero inputs read as signed zero before magnitude ordering.
        vpandd  zmm2, zmm0, zmm27
        vpandd  zmm3, zmm1, zmm27
        vpsrld  zmm16, zmm2, 23
        vpsrld  zmm17, zmm3, 23
        vpcmpd  k1, zmm16, zmm29, 0
        vpcmpd  k2, zmm17, zmm29, 0
        vpmovm2d zmm4, k1
        vpternlogd zmm0, zmm4, zmm26, $B0
        vpmovm2d zmm4, k2
        vpternlogd zmm1, zmm4, zmm26, $B0
        vpandd  zmm2, zmm0, zmm27
        vpandd  zmm3, zmm1, zmm27
        vpcmpud k1, zmm2, zmm3, 1
        vpmovm2d zmm4, k1
        vpxord  zmm5, zmm0, zmm1
        vpandd  zmm5, zmm5, zmm4
        vpxord  zmm0, zmm0, zmm5
        vpxord  zmm1, zmm1, zmm5
        vpandd  zmm2, zmm0, zmm27
        vpandd  zmm3, zmm1, zmm27
        vpsrld  zmm16, zmm2, 23
        vpsrld  zmm17, zmm3, 23
        vpandd  zmm21, zmm0, zmm26
        vpandd  zmm22, zmm0, zmm1
        vpandd  zmm22, zmm22, zmm26
        vpxord  zmm20, zmm0, zmm1
        vpsrad  zmm20, zmm20, 31
        vpandd  zmm18, zmm0, zmm28
        vpandd  zmm19, zmm1, zmm28
        vpbroadcastd zmm25, [rip + WaveHidden]
        vpord   zmm18, zmm18, zmm25
        vpord   zmm19, zmm19, zmm25
        vpcmpd  k1, zmm16, zmm29, 0
        vpcmpd  k2, zmm17, zmm29, 0
        vpmovm2d zmm4, k1
        vpandnd zmm18, zmm4, zmm18
        vpmovm2d zmm4, k2
        vpandnd zmm19, zmm4, zmm19
        vpslld  zmm18, zmm18, 3
        vpslld  zmm19, zmm19, 3
        vpsubd  zmm17, zmm16, zmm17
        vpsrlvd zmm19, zmm19, zmm17
        vpbroadcastd zmm25, [rip + WaveAlign]
        vpandd  zmm19, zmm19, zmm25
        vpxord  zmm19, zmm19, zmm20
        vpsubd  zmm19, zmm19, zmm20
        vpaddd  zmm23, zmm18, zmm19
        vpcmpd  k3, zmm23, zmm29, 0
        vplzcntd zmm24, zmm23
        vpbroadcastd zmm25, [rip + Wave5]
        vpaddd  zmm16, zmm16, zmm25
        vpsubd  zmm16, zmm16, zmm24
        vpsllvd zmm0, zmm23, zmm24
        vpsrld  zmm0, zmm0, 8
        kxorw   k2, k2, k2                   // no multiplier correction
        jmp     @@Pack
@@Multiply:
        vpandd  zmm2, zmm0, zmm27
        vpandd  zmm3, zmm1, zmm27
        vpsrld  zmm16, zmm2, 23
        vpsrld  zmm17, zmm3, 23
        vpcmpd  k1, zmm16, zmm29, 0
        vpcmpd  k3, zmm17, zmm29, 0
        korw    k3, k3, k1
        vpxord  zmm21, zmm0, zmm1
        vpandd  zmm21, zmm21, zmm26
        vmovdqa32 zmm22, zmm21
        vpaddd  zmm16, zmm16, zmm17
        vpbroadcastd zmm25, [rip + Wave127]
        vpsubd  zmm16, zmm16, zmm25
        vpandd  zmm18, zmm0, zmm28
        vpandd  zmm19, zmm1, zmm28
        kxorw   k2, k2, k2
        cmp     byte ptr [rip + PS2MulLostBit], 0
        je      @@Product
        vpcmpd  k2, zmm18, zmm29, 0
        knotw   k1, k3
        kandw   k2, k2, k1
        vpcmpd  k1, zmm16, zmm29, 6
        kandw   k2, k2, k1
        vpbroadcastd zmm25, [rip + Wave255]
        vpcmpd  k1, zmm16, zmm25, 2
        kandw   k2, k2, k1
        vpslld  zmm4, zmm1, 1
        vpandd  zmm4, zmm4, zmm1
        vpslld  zmm4, zmm4, 1
        vpbroadcastd zmm25, [rip + WaveOdd]
        vpternlogd zmm4, zmm1, zmm25, $08
        vptestmd k1, zmm4, zmm4
        kandw   k2, k2, k1
@@Product:
        vpbroadcastd zmm25, [rip + WaveHidden]
        vpord   zmm18, zmm18, zmm25
        vpord   zmm19, zmm19, zmm25
        vpmovzxdq zmm18, ymm18
        vpmovzxdq zmm19, ymm19
        vpmuludq zmm18, zmm18, zmm19
        vpsrlq  zmm19, zmm18, 47
        vpmovqd ymm23, zmm19
        vpaddd  zmm16, zmm16, zmm23
        vpbroadcastq zmm25, [rip + Wave23]
        vpaddq  zmm19, zmm19, zmm25
        vpsrlvq zmm18, zmm18, zmm19
        vpmovqd ymm0, zmm18
@@Pack:
        // k3 = exact zero, k2 = lost-bit correction; k4/k5 are O/U.
        vpbroadcastd zmm25, [rip + Wave255]
        vpcmpd  k4, zmm16, zmm25, 6
        vpcmpd  k5, zmm16, zmm29, 2
        knotw   k1, k3
        kandw   k4, k4, k1
        kandw   k5, k5, k1
        vpandd  zmm0, zmm0, zmm28
        vpslld  zmm16, zmm16, 23
        vpord   zmm0, zmm0, zmm16
        vpord   zmm0, zmm0, zmm21
        vpmovm2d zmm4, k4
        vpord   zmm5, zmm21, zmm27
        vpternlogd zmm0, zmm4, zmm5, $B8
        vpmovm2d zmm4, k5
        vpternlogd zmm0, zmm4, zmm21, $B8
        vpmovm2d zmm4, k3
        vpternlogd zmm0, zmm4, zmm22, $B8
        vpmovm2d zmm4, k2
        vpaddd  zmm0, zmm0, zmm4
        // Each wave contributes sticky flags. Only the original last term
        // determines current O/U, even if it was scheduled in an early wave.
        kmovw   eax, k4
        and     eax, [r8 + 328]
        jz      @@Underflow
        or      r10d, FCRStickyOverflow
        test    dword ptr [r8 + 332], eax
        jz      @@Underflow
        or      r10d, FCROverflow
@@Underflow:
        kmovw   eax, k5
        and     eax, [r8 + 328]
        jz      @@Commit
        or      r10d, FCRStickyUnderflow
        test    dword ptr [r8 + 332], eax
        jz      @@Commit
        or      r10d, FCRUnderflow
@@Commit:
        vmovdqu32 zmm2, [r8 + 192]
        vpermd  zmm2, zmm2, zmm0
        kmovw   k1, [r8 + 320]
        vpmovm2d zmm4, k1
        vpternlogd zmm30, zmm4, zmm2, $B8
        vmovdqu32 zmm2, [r8 + 256]
        vpermd  zmm2, zmm2, zmm0
        kmovw   k1, [r8 + 324]
        vpmovm2d zmm4, k1
        vpternlogd zmm31, zmm4, zmm2, $B8
        add     r8, 340
        dec     r9d
        jnz     @@Next
        cmp     dword ptr [r8 + 336], 0
        je      @@DirectCommit
        // The extra descriptor gathers final guest values from their slots.
        vmovdqu32 zmm0, [r8]
        vpermi2d zmm0, zmm30, zmm31
        vmovdqu32 zmm2, [rcx]
        kmovw   k1, [r8 + 320]
        vpmovm2d zmm4, k1
        vpternlogd zmm2, zmm4, zmm0, $B8
        vmovdqu32 [rcx], zmm2
        vmovdqu32 zmm0, [r8 + 64]
        vpermi2d zmm0, zmm30, zmm31
        vmovdqu32 zmm2, [rcx + 64]
        kmovw   k1, [r8 + 324]
        vpmovm2d zmm4, k1
        vpternlogd zmm2, zmm4, zmm0, $B8
        vmovdqu32 [rcx + 64], zmm2
        jmp     @@Committed
@@DirectCommit:
        vmovdqu32 [rcx], zmm30
        vmovdqu32 [rcx + 64], zmm31
@@Committed:
        mov     [rdx], r10d
        // Publish a cache entry only once the original region has committed.
        test    r11, r11
        jz      @@Return
        vmovdqu32 zmm0, [rcx]
        vmovdqu32 [r11 + 128], zmm0
        vmovdqu32 zmm0, [rcx + 64]
        vmovdqu32 [r11 + 192], zmm0
        mov     [r11 + 260], r10d
        mov     byte ptr [r11 + 273], 1
@@Return:
        vzeroupper
end;

// A constant source word is one input value even when the guest loads it
// repeatedly. Stores retain the value and address of that original cut.
function BuildMappedFloatPlan(const Words: array of Cardinal; out Plan: TEEFloatMappedPlan): Boolean;
var
  Current: array[0..31] of Integer;
  Values: TArray<TEEFloatMappedValue>;
  Terms: TEEFloatTerms;
  UseCounts, Slots, OutputSlots, WaveReads: TArray<Integer>;
  Ready, Done: TArray<Boolean>;
  Written, FreeSlots: Cardinal;
  Live, StoreCount: Integer;

  function AddValue(Kind, Index: Integer): Integer;
  begin
    Result := Length(Values);
    SetLength(Values, Result + 1);
    Values[Result].Kind := Kind;
    Values[Result].Index := Index;
  end;

  procedure AddOutput(Kind, Index, Value: Integer);
  begin
    var Item: TEEFloatMappedSlot;
    Item.Kind := Kind;
    Item.Index := Index;
    Item.Slot := Value;
    Plan.Outputs := Plan.Outputs + [Item];
  end;

  function TakeSlot(Value: Integer): Integer;
  begin
    for var R := 0 to 31 do
      if (FreeSlots and (Cardinal(1) shl R)) <> 0 then
      begin
        FreeSlots := FreeSlots and not (Cardinal(1) shl R);
        Slots[Value] := R;
        Inc(Live);
        Exit(R);
      end;
    Result := -1;
  end;

  procedure Consume(Value: Integer);
  begin
    Dec(UseCounts[Value]);
    if UseCounts[Value] = 0 then
    begin
      FreeSlots := FreeSlots or (Cardinal(1) shl Slots[Value]);
      Dec(Live);
    end;
  end;

begin
  Result := False;
  Plan := Default(TEEFloatMappedPlan);
  Plan.ReadBase := -1;
  Plan.WriteBase := -1;
  Plan.ReadMin := MaxInt;
  Plan.WriteMin := MaxInt;
  Plan.ReadMax := -MaxInt;
  Plan.WriteMax := -MaxInt;
  Written := 0;
  StoreCount := 0;
  for var R := 0 to 31 do
    Current[R] := AddValue(0, R);
  for var W in Words do
  begin
    var Major := W shr 26;
    var Reg := Integer((W shr 16) and 31);
    if (Major = $31) or (Major = $39) then
    begin
      var Base := Integer((W shr 21) and 31);
      var Offset := Integer(SmallInt(Word(W)));
      if (Offset and 3) <> 0 then
        Exit;
      if Major = $31 then
      begin
        if Plan.ReadBase = -1 then
          Plan.ReadBase := Base
        else if Plan.ReadBase <> Base then
          Exit;
        Plan.ReadMin := Min(Plan.ReadMin, Offset);
        Plan.ReadMax := Max(Plan.ReadMax, Offset);
        var Value := -1;
        for var I := 32 to High(Values) do
          if (Values[I].Kind = 1) and (Values[I].Index = Offset) then
          begin
            Value := I;
            Break;
          end;
        if Value < 0 then
          Value := AddValue(1, Offset);
        Current[Reg] := Value;
        Written := Written or (Cardinal(1) shl Reg);
      end
      else
      begin
        if Plan.WriteBase = -1 then
          Plan.WriteBase := Base
        else if Plan.WriteBase <> Base then
          Exit;
        Plan.WriteMin := Min(Plan.WriteMin, Offset);
        Plan.WriteMax := Max(Plan.WriteMax, Offset);
        AddOutput(1, Offset, Current[Reg]);
        Inc(StoreCount);
      end;
    end
    else if ((W shr 21) = $230) and ((W and 63) <= 2) then
    begin
      var Dest := Integer((W shr 6) and 31);
      var A := Integer((W shr 11) and 31);
      SetLength(Terms, Length(Terms) + 1);
      Terms[High(Terms)].A := Current[A];
      Terms[High(Terms)].B := Current[Reg];
      Terms[High(Terms)].Dest := AddValue(-1, 0);
      Terms[High(Terms)].Op := W and 63;
      Current[Dest] := Terms[High(Terms)].Dest;
      Written := Written or (Cardinal(1) shl Dest);
    end
    else
      Exit;
  end;
  if (Plan.ReadBase < 0) or (StoreCount < 2) or (Length(Terms) < 16) or (Length(Words) < 48)
    or (Plan.ReadMax - Plan.ReadMin > 252) or (Plan.WriteMax - Plan.WriteMin > 252) then
    Exit;
  for var R := 0 to 31 do
    if (Written and (Cardinal(1) shl R)) <> 0 then
      AddOutput(0, R, Current[R]);

  SetLength(UseCounts, Length(Values));
  SetLength(Slots, Length(Values));
  SetLength(Ready, Length(Values));
  SetLength(OutputSlots, Length(Values));
  SetLength(WaveReads, Length(Values));
  SetLength(Done, Length(Terms));
  for var T in Terms do
  begin
    Inc(UseCounts[T.A]);
    Inc(UseCounts[T.B]);
  end;
  for var O in Plan.Outputs do
    Inc(UseCounts[O.Slot]);
  FreeSlots := $FFFFFFFF;
  Live := 0;
  for var I := 0 to High(Values) do
  begin
    OutputSlots[I] := -1;
    if (Values[I].Kind >= 0) and (UseCounts[I] > 0) then
    begin
      var Input: TEEFloatMappedSlot;
      Input.Kind := Values[I].Kind;
      Input.Index := Values[I].Index;
      Input.Slot := TakeSlot(I);
      if Input.Slot < 0 then
        Exit;
      Plan.Inputs := Plan.Inputs + [Input];
      Ready[I] := True;
    end;
  end;

  var Remaining := Length(Terms);
  while Remaining > 0 do
  begin
    var Groups: array[0..1, 0..7] of Integer;
    var Counts: array[0..1] of Integer;
    Counts[0] := 0;
    Counts[1] := 0;
    for var I := 0 to High(Terms) do
      if not Done[I] and Ready[Terms[I].A] and Ready[Terms[I].B] then
      begin
        var Kind := Ord(Terms[I].Op = 2);
        if Counts[Kind] < 8 then
        begin
          Groups[Kind, Counts[Kind]] := I;
          Inc(Counts[Kind]);
        end;
      end;
    // Select the widest ready wave that fits after its last-use releases.
    // This allows long independent chains without spilling intermediates.
    var BestKind := 0;
    var BestCount := 0;
    var BestGrowth := MaxInt;
    for var Kind := 0 to 1 do
    begin
      FillChar(WaveReads[0], Length(WaveReads) * SizeOf(Integer), 0);
      var Growth := 0;
      for var L := 0 to Counts[Kind] - 1 do
      begin
        var T := Terms[Groups[Kind, L]];
        Inc(WaveReads[T.A]);
        if WaveReads[T.A] = UseCounts[T.A] then
          Dec(Growth);
        Inc(WaveReads[T.B]);
        if WaveReads[T.B] = UseCounts[T.B] then
          Dec(Growth);
        if UseCounts[T.Dest] > 0 then
          Inc(Growth);
        if (Live + Growth <= 32) and ((L + 1 > BestCount)
          or ((L + 1 = BestCount) and ((Growth < BestGrowth)
          or ((Growth = BestGrowth) and (Groups[Kind, 0] < Groups[BestKind, 0]))))) then
        begin
          BestKind := Kind;
          BestCount := L + 1;
          BestGrowth := Growth;
        end;
      end;
    end;
    if BestCount = 0 then
      Exit;
    var Wave := Default(TEEFloatWave);
    Wave.Multiply := BestKind;
    for var L := 0 to BestCount - 1 do
    begin
      var I := Groups[BestKind, L];
      var T := Terms[I];
      Wave.SourceA[L] := Slots[T.A];
      Wave.SourceB[L] := Slots[T.B];
      if T.Op = 1 then
        Wave.Subtract[L] := $80000000;
      Wave.Active := Wave.Active or (Cardinal(1) shl L);
      if I = High(Terms) then
        Wave.Last := Cardinal(1) shl L;
      Consume(T.A);
      Consume(T.B);
      Done[I] := True;
      Ready[T.Dest] := True;
      Dec(Remaining);
    end;
    for var L := 0 to BestCount - 1 do
    begin
      var T := Terms[Groups[BestKind, L]];
      if UseCounts[T.Dest] = 0 then
        Continue;
      var R := TakeSlot(T.Dest);
      if R < 0 then
        Exit;
      if R < 16 then
      begin
        Wave.LowMask := Wave.LowMask or (Cardinal(1) shl R);
        Wave.ToLow[R] := L;
      end
      else
      begin
        Wave.HighMask := Wave.HighMask or (Cardinal(1) shl (R - 16));
        Wave.ToHigh[R - 16] := L;
      end;
    end;
    Plan.Waves := Plan.Waves + [Wave];
  end;

  var Output := Default(TEEFloatWave);
  Output.Multiply := 1;
  var OutputCount := 0;
  for var I := 0 to High(Plan.Outputs) do
  begin
    var Value := Plan.Outputs[I].Slot;
    if OutputSlots[Value] < 0 then
    begin
      if OutputCount = 32 then
        Exit;
      OutputSlots[Value] := OutputCount;
      if OutputCount < 16 then
      begin
        Output.SourceA[OutputCount] := Slots[Value];
        Output.LowMask := Output.LowMask or (Cardinal(1) shl OutputCount);
      end
      else
      begin
        Output.SourceB[OutputCount - 16] := Slots[Value];
        Output.HighMask := Output.HighMask or (Cardinal(1) shl (OutputCount - 16));
      end;
      Inc(OutputCount);
    end;
    Plan.Outputs[I].Slot := OutputSlots[Value];
  end;
  Plan.Waves := Plan.Waves + [Output];
  Plan.Instructions := Length(Words);
  Plan.Terms := Length(Terms);
  Plan.WaveCount := Length(Plan.Waves) - 1;
  Result := True;
end;

// Plan a larger mapped region as a sequence of ordinary 32-slot numerical
// stages. Memory values are versioned by the original base and word offset.
function BuildStagedFloatPlan(const Words: array of Cardinal; out Plan: TEEFloatMappedPlan): Boolean;
type
  TGroup = record
    Terms: array[0..7] of Integer;
    Count: Integer;
  end;
var
  Current: array[0..31] of Integer;
  Memory: TArray<TEEFloatStagedWord>;
  Terms: TEEFloatTerms;
  Groups: TArray<TGroup>;
  Ready, Done, FinalValues: TArray<Boolean>;
  Written: Cardinal;
  ValueCount: Integer;

  function NewValue: Integer;
  begin
    Result := ValueCount;
    Inc(ValueCount);
  end;

  procedure AddSpan(var Spans: TArray<TEEFloatStagedSpan>; Base, Offset: Integer);
  begin
    for var I := 0 to High(Spans) do
      if Spans[I].Base = Base then
      begin
        Spans[I].First := Min(Spans[I].First, Offset);
        Spans[I].Last := Max(Spans[I].Last, Offset);
        Exit;
      end;
    var Span: TEEFloatStagedSpan;
    Span.Base := Base;
    Span.First := Offset;
    Span.Last := Offset;
    Spans := Spans + [Span];
  end;

  function MakeStage(First, Past: Integer; out Stage: TEEFloatStage): Boolean;
  var
    Defines, Needed: TArray<Boolean>;
    UseCounts, Slots: TArray<Integer>;
    FreeSlots: Cardinal;

    function Allocate(Value: Integer): Integer;
    begin
      for var R := 0 to 31 do
        if (FreeSlots and (Cardinal(1) shl R)) <> 0 then
        begin
          FreeSlots := FreeSlots and not (Cardinal(1) shl R);
          Slots[Value] := R;
          Exit(R);
        end;
      Result := -1;
    end;

    procedure Consume(Value: Integer);
    begin
      Dec(UseCounts[Value]);
      if UseCounts[Value] = 0 then
        FreeSlots := FreeSlots or (Cardinal(1) shl Slots[Value]);
    end;

    procedure AddSlot(var List: TArray<TEEFloatStageSlot>; Slot, Value: Integer);
    begin
      var Item: TEEFloatStageSlot;
      Item.Slot := Slot;
      Item.Value := Value;
      List := List + [Item];
    end;

  begin
    Result := False;
    Stage := Default(TEEFloatStage);
    SetLength(Defines, ValueCount);
    Needed := Copy(FinalValues);
    SetLength(UseCounts, ValueCount);
    SetLength(Slots, ValueCount);
    for var G := First to Past - 1 do
      for var L := 0 to Groups[G].Count - 1 do
      begin
        var T := Terms[Groups[G].Terms[L]];
        Defines[T.Dest] := True;
        Inc(UseCounts[T.A]);
        Inc(UseCounts[T.B]);
      end;
    for var G := Past to High(Groups) do
      for var L := 0 to Groups[G].Count - 1 do
      begin
        var T := Terms[Groups[G].Terms[L]];
        Needed[T.A] := True;
        Needed[T.B] := True;
      end;
    FreeSlots := $FFFFFFFF;
    for var V := 0 to ValueCount - 1 do
      if Defines[V] then
      begin
        if Needed[V] then
          Inc(UseCounts[V]);
      end
      else if UseCounts[V] > 0 then
      begin
        var R := Allocate(V);
        if R < 0 then
          Exit;
        AddSlot(Stage.Inputs, R, V);
      end;
    SetLength(Stage.Waves, Past - First + 1);
    for var G := First to Past - 1 do
    begin
      var Wave: PEEFloatWave := @Stage.Waves[G - First];
      Wave.Multiply := Ord(Terms[Groups[G].Terms[0]].Op = 2);
      for var L := 0 to Groups[G].Count - 1 do
      begin
        var I := Groups[G].Terms[L];
        var T := Terms[I];
        Wave.SourceA[L] := Slots[T.A];
        Wave.SourceB[L] := Slots[T.B];
        if T.Op = 1 then
          Wave.Subtract[L] := $80000000;
        Wave.Active := Wave.Active or (Cardinal(1) shl L);
        if I = High(Terms) then
          Wave.Last := Cardinal(1) shl L;
      end;
      // All lanes read the old slots before any result replaces one.
      for var L := 0 to Groups[G].Count - 1 do
      begin
        var T := Terms[Groups[G].Terms[L]];
        Consume(T.A);
        Consume(T.B);
      end;
      for var L := 0 to Groups[G].Count - 1 do
      begin
        var T := Terms[Groups[G].Terms[L]];
        if UseCounts[T.Dest] = 0 then
          Continue;
        var R := Allocate(T.Dest);
        if R < 0 then
          Exit;
        if R < 16 then
        begin
          Wave.LowMask := Wave.LowMask or (Cardinal(1) shl R);
          Wave.ToLow[R] := L;
        end
        else
        begin
          Wave.HighMask := Wave.HighMask or (Cardinal(1) shl (R - 16));
          Wave.ToHigh[R - 16] := L;
        end;
      end;
    end;
    // The zero sentinel requests the ordinary direct physical-slot commit.
    for var V := 0 to ValueCount - 1 do
      if Defines[V] and Needed[V] then
        AddSlot(Stage.Outputs, Slots[V], V);
    Result := True;
  end;

begin
  Result := False;
  Plan := Default(TEEFloatMappedPlan);
  if (Length(Words) < 96) or (Length(Words) > 256) then
    Exit;
  ValueCount := 32;
  Written := 0;
  for var R := 0 to 31 do
    Current[R] := R;
  for var W in Words do
  begin
    var Major := W shr 26;
    var Reg := Integer((W shr 16) and 31);
    if Major in [$31, $39] then
    begin
      var Base := Integer((W shr 21) and 31);
      var Offset := Integer(SmallInt(Word(W)));
      if (Offset and 3) <> 0 then
        Exit;
      var Index := -1;
      for var I := 0 to High(Memory) do
        if (Memory[I].Base = Base) and (Memory[I].Offset = Offset) then
        begin
          Index := I;
          Break;
        end;
      var Item: TEEFloatStagedWord;
      Item.Base := Base;
      Item.Offset := Offset;
      if Major = $31 then
      begin
        AddSpan(Plan.StageReads, Base, Offset);
        if Index < 0 then
        begin
          Item.Value := NewValue;
          Plan.StageInputs := Plan.StageInputs + [Item];
          Memory := Memory + [Item];
          Index := High(Memory);
        end;
        Current[Reg] := Memory[Index].Value;
        Written := Written or (Cardinal(1) shl Reg);
      end
      else
      begin
        AddSpan(Plan.StageWrites, Base, Offset);
        Item.Value := Current[Reg];
        Plan.StageStores := Plan.StageStores + [Item];
        if Index < 0 then
          Memory := Memory + [Item]
        else
          Memory[Index] := Item;
      end;
    end
    else if ((W shr 21) = $230) and ((W and 63) <= 2) then
    begin
      var Dest := Integer((W shr 6) and 31);
      SetLength(Terms, Length(Terms) + 1);
      Terms[High(Terms)].A := Current[(W shr 11) and 31];
      Terms[High(Terms)].B := Current[Reg];
      Terms[High(Terms)].Op := W and 63;
      Terms[High(Terms)].Dest := NewValue;
      Current[Dest] := Terms[High(Terms)].Dest;
      Written := Written or (Cardinal(1) shl Dest);
    end
    else
      Exit;
  end;
  if (Length(Terms) < 64) or (Length(Plan.StageInputs) = 0) or (Length(Plan.StageStores) < 2) then
    Exit;
  for var Span in Plan.StageReads do
    if Span.Last - Span.First > 252 then
      Exit;
  for var Span in Plan.StageWrites do
    if Span.Last - Span.First > 252 then
      Exit;
  SetLength(FinalValues, ValueCount);
  for var Item in Plan.StageStores do
    FinalValues[Item.Value] := True;
  for var R := 0 to 31 do
    if (Written and (Cardinal(1) shl R)) <> 0 then
    begin
      var Item: TEEFloatStageSlot;
      Item.Slot := R;
      Item.Value := Current[R];
      Plan.StageFPRs := Plan.StageFPRs + [Item];
      FinalValues[Item.Value] := True;
    end;

  SetLength(Ready, ValueCount);
  SetLength(Done, Length(Terms));
  FillChar(Ready[0], Length(Ready)*SizeOf(Boolean), 1);
  for var T in Terms do
    Ready[T.Dest] := False;
  var Remaining := Length(Terms);
  while Remaining > 0 do
  begin
    var Options: array[0..1] of TGroup;
    FillChar(Options, SizeOf(Options), 0);
    for var I := 0 to High(Terms) do
    begin
      // The original final arithmetic is a sink. Keeping it last also
      // preserves the current O/U flags across stage boundaries.
      if Done[I] or ((I = High(Terms)) and (Remaining <> 1)) then
        Continue;
      var T := Terms[I];
      var Kind := Ord(T.Op = 2);
      if Ready[T.A] and Ready[T.B] and (Options[Kind].Count < 8) then
      begin
        Options[Kind].Terms[Options[Kind].Count] := I;
        Inc(Options[Kind].Count);
      end;
    end;
    var Selected := Options[0];
    if Options[1].Count > Selected.Count then
      Selected := Options[1];
    if Selected.Count = 0 then
      Exit;
    for var L := 0 to Selected.Count - 1 do
    begin
      var I := Selected.Terms[L];
      Done[I] := True;
      Ready[Terms[I].Dest] := True;
      Dec(Remaining);
    end;
    Groups := Groups + [Selected];
  end;

  // Choose the fewest stages, then the fewest values crossing their
  // boundaries. This only runs when the original single-file plan failed.
  var BestCount, BestCopies, BestPast: TArray<Integer>;
  var Chosen: TArray<TEEFloatStage>;
  SetLength(BestCount, Length(Groups) + 1);
  SetLength(BestCopies, Length(BestCount));
  SetLength(BestPast, Length(Groups));
  SetLength(Chosen, Length(Groups));
  for var First := High(Groups) downto 0 do
  begin
    BestCount[First] := MaxInt;
    for var Past := First + 1 to Length(Groups) do
    begin
      if BestCount[Past] = MaxInt then
        Continue;
      var Count := BestCount[Past] + 1;
      if Count > BestCount[First] then
        Continue;
      var Stage: TEEFloatStage;
      if not MakeStage(First, Past, Stage) then
        Continue;
      var Copies := BestCopies[Past] + Length(Stage.Inputs) + Length(Stage.Outputs);
      if (Count < BestCount[First]) or ((Count = BestCount[First]) and (Copies < BestCopies[First])) then
      begin
        BestCount[First] := Count;
        BestCopies[First] := Copies;
        BestPast[First] := Past;
        Chosen[First] := Stage;
      end;
    end;
  end;
  if (BestCount[0] = MaxInt) or (BestCount[0] > 8) or (Length(Groups) * 3 > Length(Terms)) then
    Exit;
  var First := 0;
  while First < Length(Groups) do
  begin
    Plan.Stages := Plan.Stages + [Chosen[First]];
    First := BestPast[First];
  end;
  Plan.Instructions := Length(Words);
  Plan.Terms := Length(Terms);
  Plan.WaveCount := Length(Groups);
  Result := True;
end;

// The staged file is the complete numerical input, including each actual
// memory word. Reuse the existing exact cache; stores and generation updates
// still run at their original mapped-region commit.
procedure PrepareMappedFloatCache(var Plan: TEEFloatMappedPlan);
begin
  if (Plan.Terms < 96) or (Plan.WaveCount < 16) then
    Exit;
  SetLength(Plan.Waves, Plan.WaveCount + 2);
  Plan.Waves[Plan.WaveCount].Subtract[2] := 1;
  Plan.Waves[Plan.WaveCount + 1] := Default(TEEFloatWave);
  var Cache := PEEFloatCache(@Plan.Waves[Plan.WaveCount + 1]);
  for var Item in Plan.Inputs do
    Cache.InputMask := Cache.InputMask or (Cardinal(1) shl Item.Slot);
  Cache.WrittenMask := Plan.Waves[Plan.WaveCount].LowMask or (Plan.Waves[Plan.WaveCount].HighMask shl 16);
  Cache.MissLimit := 16;
  Cache.PauseLimit := 256;
  // A region starts with the inexpensive unproven policy. Only an actual
  // exact hit warrants keeping its previous result through longer gaps.
  Cache.HitLimit := 64;
  Cache.HitPause := 32;
end;

function ResolveMappedFloatSpans(ReadAddress, WriteAddress: Cardinal; ReadMap, WriteMap: PEEPageMap;
  GenMap: PEEGenMap; const Plan: TEEFloatMappedPlan; out Input, Output: PByte; out Gen: PCardinal): Boolean;

  function Resolve(Address: Cardinal; FirstOffset, LastOffset: Integer; Map: PEEPageMap;
    out Host: PByte; out Page: Cardinal): Boolean;
  begin
    var First := Cardinal(Int64(Address) + FirstOffset);
    var Last := Cardinal(Int64(Address) + LastOffset);
    Page := First shr 12;
    Result := False;
    if ((First and 3) <> 0) or (First > Last) or (Page <> Last shr 12) then
      Exit;
    var P := Map^[Page];
    if P = nil then
      Exit;
    Host := P + (First and $FFF);
    Result := True;
  end;

begin
  Result := False;
  var ReadPage, WritePage: Cardinal;
  if not Resolve(ReadAddress, Plan.ReadMin, Plan.ReadMax, ReadMap, Input, ReadPage)
    or not Resolve(WriteAddress, Plan.WriteMin, Plan.WriteMax, WriteMap, Output, WritePage) then
    Exit;
  Gen := GenMap^[WritePage];
  if Gen = nil then
    Exit;
  // Compare the actual mapped host ranges, not virtual addresses. If the
  // bounds overlap, check the individual staged words and ordered stores.
  var Overlap: Boolean;
  if NativeUInt(Input) <= NativeUInt(Output) then
    Overlap := NativeUInt(Output) - NativeUInt(Input) < NativeUInt(Plan.ReadMax - Plan.ReadMin + 4)
  else
    Overlap := NativeUInt(Input) - NativeUInt(Output) < NativeUInt(Plan.WriteMax - Plan.WriteMin + 4);
  if Overlap then
    for var ReadWord in Plan.Inputs do
    begin
      if ReadWord.Kind <> 1 then
        Continue;
      var ReadAt := NativeUInt(Input + (ReadWord.Index - Plan.ReadMin));
      for var StoreWord in Plan.Outputs do
      begin
        if StoreWord.Kind <> 1 then
          Continue;
        var WriteAt := NativeUInt(Output + (StoreWord.Index - Plan.WriteMin));
        if ReadAt <= WriteAt then
        begin
          if WriteAt - ReadAt < 4 then
            Exit;
        end
        else if ReadAt - WriteAt < 4 then
          Exit;
      end;
    end;
  Result := True;
end;

// The caller has validated both complete mapped physical spans. All input
// words are immutable for this region; stage final values before any store.
procedure RunMappedFloatPlan(FPR, FCR: PCardinal; Input, Output: PByte; Gen: PCardinal; const Plan: TEEFloatMappedPlan);
var
  Scratch: array[0..31] of Cardinal;
begin
  FillChar(Scratch, SizeOf(Scratch), 0);
  for var Item in Plan.Inputs do
    if Item.Kind = 0 then
      Scratch[Item.Slot] := FPR[Item.Index]
    else
      Scratch[Item.Slot] := PCardinal(Input + (Item.Index - Plan.ReadMin))^;
  var Flags := FCR^;
  RunFloatWaves(@Scratch[0], @Flags, @Plan.Waves[0], Plan.WaveCount);
  for var Item in Plan.Outputs do
    if Item.Kind = 0 then
      FPR[Item.Index] := Scratch[Item.Slot]
    else
    begin
      PCardinal(Output + (Item.Index - Plan.WriteMin))^ := Scratch[Item.Slot];
      Gen^ := Cardinal(UInt64(Gen^) + 1);
    end;
  FCR^ := Flags;
end;

// The whole range is certified before the first guest change. Only memory
// owned by the EE can be staged; MMIO, other devices, aliases and page splits
// use the existing per-instruction paths.
function TEECPU.MappedMemoryStable(P: PByte; Size: NativeUInt): Boolean;
begin
  if FBus.IsEERAM(P, Size) then
    Exit(True);
  // The scratchpad DMA channels also run on the EE side. The VU1 domain
  // only reads it while the EE executes a native block.
  Result := False;
  if NativeUInt(P) < NativeUInt(FScratch) then
    Exit;
  var Offset := NativeUInt(P) - NativeUInt(FScratch);
  Result := (Offset <= PS2ScratchpadSize) and (Size <= PS2ScratchpadSize - Offset);
end;

// Resolve every original memory span before changing the guest. Cross-base
// aliasing would invalidate the static memory versions, so it uses the
// original instructions. Same-base forwarding requires identical live maps.
function TEECPU.RunStagedFloatRegion(Plan: PEEFloatMappedPlan): Boolean;
var
  ReadHost, WriteHost: array[0..31] of PByte;
  ReadPage, WritePage: array[0..31] of Cardinal;
  ReadMin, WriteMin: array[0..31] of Integer;
  WriteGen: array[0..31] of PCardinal;
  Frame: array[0..287] of Cardinal;
  Scratch: array[0..31] of Cardinal;

  function Resolve(const Span: TEEFloatStagedSpan; Map: PEEPageMap; out Host: PByte; out Page: Cardinal): Boolean;
  begin
    var Base: Cardinal := 0;
    if Span.Base <> 0 then
      Base := Cardinal(S.GPR[Span.Base].Lo);
    var First := Cardinal(Int64(Base) + Span.First);
    var Last := Cardinal(Int64(Base) + Span.Last);
    Page := First shr 12;
    Result := False;
    if ((First and 3) <> 0) or (First > Last) or (Page <> Last shr 12) then
      Exit;
    var P := Map^[Page];
    if P = nil then
      Exit;
    Host := P + (First and $FFF);
    Result := MappedMemoryStable(Host, NativeUInt(Last - First + 4));
  end;

begin
  Result := False;
  for var R in Plan.StageReads do
  begin
    if not Resolve(R, FReadMap, ReadHost[R.Base], ReadPage[R.Base]) then
      Exit;
    ReadMin[R.Base] := R.First;
  end;
  for var W in Plan.StageWrites do
  begin
    if not Resolve(W, FWriteMap, WriteHost[W.Base], WritePage[W.Base]) then
      Exit;
    WriteMin[W.Base] := W.First;
    WriteGen[W.Base] := FGenMap^[WritePage[W.Base]];
    if WriteGen[W.Base] = nil then
      Exit;
  end;
  for var R in Plan.StageReads do
    for var W in Plan.StageWrites do
    begin
      var A := NativeUInt(ReadHost[R.Base]);
      var B := NativeUInt(WriteHost[W.Base]);
      if R.Base = W.Base then
      begin
        if (ReadPage[R.Base] <> WritePage[W.Base])
          or (FReadMap^[ReadPage[R.Base]] <> FWriteMap^[WritePage[W.Base]]) then
          Exit;
      end
      else if ((A <= B) and (B - A < NativeUInt(R.Last - R.First + 4)))
        or ((B < A) and (A - B < NativeUInt(W.Last - W.First + 4))) then
        Exit;
    end;

  Move(S.FPR[0], Frame[0], SizeOf(Scratch));
  for var Item in Plan.StageInputs do
    Frame[Item.Value] := PCardinal(ReadHost[Item.Base] + (Item.Offset - ReadMin[Item.Base]))^;
  var Flags := S.FCR31;
  for var Stage in Plan.Stages do
  begin
    FillChar(Scratch, SizeOf(Scratch), 0);
    for var Item in Stage.Inputs do
      Scratch[Item.Slot] := Frame[Item.Value];
    RunFloatWaves(@Scratch[0], @Flags, @Stage.Waves[0], High(Stage.Waves));
    for var Item in Stage.Outputs do
      Frame[Item.Value] := Scratch[Item.Slot];
  end;
  for var Item in Plan.StageStores do
  begin
    PCardinal(WriteHost[Item.Base] + (Item.Offset - WriteMin[Item.Base]))^ := Frame[Item.Value];
    var Gen := WriteGen[Item.Base];
    Gen^ := Cardinal(UInt64(Gen^) + 1);
  end;
  for var Item in Plan.StageFPRs do
    S.FPR[Item.Slot] := Frame[Item.Value];
  S.FCR31 := Flags;
  Result := True;
end;

function TEECPU.RunMappedFloatRegion(Plan: PEEFloatMappedPlan): Boolean;
var
  Input, Output: PByte;
  Gen: PCardinal;

  function Address(Reg: Integer): Cardinal;
  begin
    if Reg = 0 then
      Result := 0
    else
      Result := Cardinal(S.GPR[Reg].Lo);
  end;


begin
  Result := False;
  if not ResolveMappedFloatSpans(Address(Plan.ReadBase), Address(Plan.WriteBase), FReadMap, FWriteMap, FGenMap, Plan^, Input, Output, Gen) then
    Exit;
  if not MappedMemoryStable(Input, NativeUInt(Plan.ReadMax - Plan.ReadMin + 4))
    or not MappedMemoryStable(Output, NativeUInt(Plan.WriteMax - Plan.WriteMin + 4)) then
    Exit;
  RunMappedFloatPlan(@S.FPR[0], @S.FCR31, Input, Output, Gen, Plan^);
  Result := True;
end;

function TEECPU.JitMappedFloatPlan(B: PEEBlock; First: Integer; out Past: Integer): PEEFloatMappedPlan;
begin
  Result := nil;
  Past := 0;
  if B.Count - First < 48 then
    Exit;
  var LastStore := First;
  var I := First;
  while I < B.Count do
  begin
    var Inst := B.Insts + I;
    var Op := Inst.Op;
    var Major := Op shr 26;
    if (Inst.Flags <> 0) or ((Major <> $31) and (Major <> $39) and (((Op shr 21) <> $230) or ((Op and 63) > 2))) then
      Break;
    Inc(I);
    if Major = $39 then
      LastStore := I;
  end;
  // End at an original store so no pure arithmetic fallback can cross the
  // join of the two native paths.
  var FirstTry := True;
  while LastStore - First >= 48 do
  begin
    var Words: TArray<Cardinal>;
    SetLength(Words, LastStore - First);
    Move(B.Code[First], Words[0], Length(Words) * SizeOf(Cardinal));
    var Plan: TEEFloatMappedPlan;
    var Accepted := BuildMappedFloatPlan(Words, Plan);
    if not Accepted and FirstTry then
      Accepted := BuildStagedFloatPlan(Words, Plan);
    FirstTry := False;
    if Accepted then
    begin
      if Length(Plan.Stages) = 0 then
        PrepareMappedFloatCache(Plan);
      var Holder: TArray<TEEFloatMappedPlan>;
      SetLength(Holder, 1);
      Holder[0] := Plan;
      if FJitMappedPlans = nil then
        FJitMappedPlans := TList<TArray<TEEFloatMappedPlan>>.Create;
      FJitMappedPlans.Add(Holder);
      Past := LastStore;
      Exit(@Holder[0]);
    end;
    Dec(LastStore);
    while (LastStore > First) and ((B.Code[LastStore - 1] shr 26) <> $39) do
      Dec(LastStore);
  end;
end;

function HostWaveInstructions: Boolean;
asm
        .NOFRAME
        mov     r10, rbx
        mov     eax, 7
        xor     ecx, ecx
        cpuid
        bt      ebx, 28                      // AVX512CD, VPLZCNTD
        setc    al
        mov     rbx, r10
end;

// The original COP1 handlers for these three operations cannot stop a
// block. No observation, memory access or delay slot may enter this span.
function TEECPU.JitEmitFloatRegion(B: PEEBlock; First: Integer): Integer;
begin
  Result := First;
  var Past := First;
  var Terms: TEEFloatTerms;
  while (Past < B.Count) and (Past - First < 48) do
  begin
    var I := B.Insts + Past;
    if (I.Flags <> 0) or ((I.Op shr 21) <> $230) or ((I.Op and 63) > 2) then
      Break;
    SetLength(Terms, Length(Terms) + 1);
    Terms[High(Terms)].A := I.S;
    Terms[High(Terms)].B := I.T;
    Terms[High(Terms)].Dest := I.D;
    Terms[High(Terms)].Op := I.Op and 63;
    Inc(Past);
  end;
  if Length(Terms) < 4 then
    Exit;
  var Waves := MakeFloatWaves(Terms);
  var Wide := False;
  for var Wave in Waves do
    Wide := Wide or (Wave.Active >= 7);
  if not Wide then
    Exit;
  // The list retains the separately allocated wave data at a fixed address
  // until the native arena is reset (including deferred resets).
  if FJitFloatPlans = nil then
    FJitFloatPlans := TList<TEEFloatWaves>.Create;
  var WaveCount := PrepareFloatCache(Waves, Terms);
  FJitFloatPlans.Add(Waves);
  var O := EEJitOff;
  FJit.Call(@RunFloatWaves, [JAddr(jrSelf, O.FPR), JAddr(jrSelf, O.FCR31),
    JImm(Int64(NativeUInt(@Waves[0]))), JImm(WaveCount)]);
  Result := Past;
end;

function TEECPU.SyncVFPair: Boolean;
begin
  Result := FCop2.SyncVFPair;
end;

// QMFC2, one non-trapping MMI and QMFC2. The MMI may consume the
// first result or write the second destination. Keep the two stores
// on their original sides of it, even when both address one GPR.
function TEECPU.JitReadVFPair(B: PEEBlock; First: Integer): Boolean;
begin
  Result := False;
  if First + 2 >= B.Count then
    Exit;
  var A := B.Insts + First;
  var M := A + 1;
  var C := A + 2;
  if (A.Flags <> 0) or (M.Flags <> 0) or (C.Flags <> 0)
    or (A.Handler <> @TEECPU.OpCOP2) or (C.Handler <> @TEECPU.OpCOP2)
    or ((A.Op and $FFE00001) <> $48200000) or ((C.Op and $FFE00001) <> $48200000)
    or (M.Handler <> @TEECPU.OpMMIKernel) then
    Exit;
  var J := FJit;
  var Slow := J.NewLabel;
  var Done := J.NewLabel;
  J.Call(@TEECPU.SyncVFPair, [JSelf]);
  J.Move(jw32, JS0, JT0);
  J.Move(jw64, JS1, JImm(Int64(NativeUInt(@FCop2.VF[0]))));
  J.VectorLoad(jv0, JMem(jrS1, Integer((A.Op shr 11) and 31) * 16));
  J.VectorStore(JMem(jrSelf, EEJitOff.GPR + A.T * 16), jv0);
  var Registers := Default(TEEJitRegisters);
  var Stop: TJitLabel := -1;
  var Fallback: TEEJitFallback;
  if not JitEmitOwn(M, Stop, Registers, 0, Fallback) or (Stop >= 0) then
    raise Exception.Create('Unexpected instruction in VF reads');
  J.BranchTest(jcEq, jw8, JS0, JS0, Slow);
  J.VectorLoad(jv0, JMem(jrS1, Integer((C.Op shr 11) and 31) * 16));
  J.VectorStore(JMem(jrSelf, EEJitOff.GPR + C.T * 16), jv0);
  J.Jump(Done);
  J.Bind(Slow);
  J.Call(@TEECPU.OpCOP2, [JSelf, JImm(Int64(NativeUInt(C)))]);
  J.Bind(Done);
  Result := True;
end;

function TEECPU.BeginVFRegisters: Boolean;
begin
  Result := FCop2.BeginVFTransfers;
end;

function TEECPU.BeginVFTransfers(Base, Offset, Bytes: Integer): PByte;
begin
  Result := BeginVFAddress(Cardinal(S.GPR[Base].Lo), Offset, Bytes);
end;

function TEECPU.BeginVFAddress(Value: Cardinal; Offset, Bytes: Integer): PByte;
begin
  Result := nil;
  var A := Cardinal(Int64(Value) + Offset) and not Cardinal(15);
  var P := FReadMap[A shr 12];
  if (P = nil) or (Integer(A and $FFF) + Bytes > 4096) then
    Exit;
  Inc(P, A and $FFF);
  if MappedMemoryStable(P, Bytes) and FCop2.BeginVFTransfers then
    Result := P;
end;

// The final CTC2 waits for the last VF write as well. It still
// writes the control register last, at the end of the decoded block.
procedure TEECPU.EndVFControl(Written: Cardinal; Count: Integer; I: PEEInst);
begin
  FCop2.EndVFTransfers(Written, 0, Count + 1);
  FCop2.WriteControl((I.Op shr 11) and 31, Cardinal(S.GPR[I.T].Lo));
end;

procedure TEECPU.EndVFTransfers(Written, Last: Cardinal; Count: Integer);
begin
  FCop2.EndVFTransfers(Written, Last, Count);
end;

// A run of SDL/SDR with a common, unchanged base. Resolve the whole
// span before the first change. Aliasing stores still read their aligned
// doubleword at the original instruction, after any earlier store.
function TEECPU.JitEmitStoreSpan(B: PEEBlock; First: Integer; out Done: TJitLabel): Integer;
begin
  Result := 0;
  var Base := B.Insts[First].S;
  var Start := Integer(B.Insts[First].Imm) and not 7;
  var Last := Start;
  var Past := First;
  var Stores := 0;
  for var K := First to Min(First + 15, B.Count - 1) do
  begin
    var I := B.Insts + K;
    if I.Flags <> 0 then
      Break;
    var H := I.Handler;
    if (H = @TEECPU.OpSDL) or (H = @TEECPU.OpSDR) then
    begin
      if I.S <> Base then
        Break;
      var Offset := Integer(I.Imm) and not 7;
      Start := Min(Start, Offset);
      Last := Max(Last, Offset);
      Inc(Stores);
      Past := K + 1;
    end
    else if (H = @TEECPU.OpSLL) or (H = @TEECPU.OpSRL) or (H = @TEECPU.OpDSRL)
      or (H = @TEECPU.OpMMIKernel) or (FMMIKernels and (H = @TEECPU.OpMMI)
      and ((I.Op and $3F) = $30) and (I.Sa = 4)) then
    begin
      if I.D = Base then
        Break;
    end
    else if (H = @TEECPU.OpANDI) or (H = @TEECPU.OpADDIU) then
    begin
      if I.T = Base then
        Break;
    end
    else if H <> @TEECPU.OpNOP then
      Break;
  end;
  var Bytes := Last - Start + 8;
  if (Stores < 3) or (Bytes > 4096) then
    Exit;

  var J := FJit;
  var O := EEJitOff;
  var Original := J.NewLabel;
  Done := J.NewLabel;
  // An aligned base makes all masks and shifts compile-time constants.
  J.Move(jw32, JT0, JMem(jrSelf, O.GPR + Base * SizeOf(TPS2Reg128)));
  if Start <> 0 then
    J.Alu(jaAdd, jw32, JT0, JImm(Start));
  J.BranchTest(jcNe, jw32, JT0, JImm(7), Original);
  J.Move(jw32, JT1, JT0);
  J.Shift(jsShr, jw32, jrT1, 12);
  J.Alu(jaAnd, jw32, JT0, JImm($FFF));
  J.Branch(jcGt, jw32, JT0, JImm(4096 - Bytes), Original);
  J.LoadIndexedPointer(jrS0, jrS4, jrT1);
  J.BranchTest(jcEq, jw64, JS0, JS0, Original);
  J.Move(jw64, JT2, JMem(jrSelf, O.WriteMap));
  J.LoadIndexedPointer(jrT2, jrT2, jrT1);
  J.Branch(jcNe, jw64, JS0, JT2, Original);
  J.Move(jw64, JS1, JMem(jrSelf, O.GenMap));
  J.LoadIndexedPointer(jrS1, jrS1, jrT1);
  J.BranchTest(jcEq, jw64, JS1, JS1, Original);
  J.Alu(jaAdd, jw64, JS0, JT0);
  J.Call(@TEECPU.MappedMemoryStable, [JSelf, JS0, JImm(Bytes)]);
  J.BranchTest(jcEq, jw8, JT0, JT0, Original);

  var Registers := Default(TEEJitRegisters);
  for var K := First to Past - 1 do
  begin
    var I := B.Insts + K;
    if (I.Handler <> @TEECPU.OpSDL) and (I.Handler <> @TEECPU.OpSDR) then
    begin
      var Stop: TJitLabel := -1;
      var Fallback: TEEJitFallback;
      if not JitEmitOwn(I, Stop, Registers, 0, Fallback) or (Stop >= 0) then
        raise Exception.Create('Unexpected instruction in partial stores');
      Continue;
    end;
    var Target := JMem(jrS0, (Integer(I.Imm) and not 7) - Start);
    var Bits := Integer(I.Imm and 7) * 8;
    var Direction := jsShl;
    if I.Handler = @TEECPU.OpSDL then
    begin
      Direction := jsShr;
      Bits := 56 - Bits;
    end;
    J.Move(jw64, JT0, JMem(jrSelf, O.GPR + I.T * SizeOf(TPS2Reg128)));
    if Bits <> 0 then
    begin
      var Keep: UInt64;
      if Direction = jsShr then
        Keep := High(UInt64) shl (64 - Bits)
      else
        Keep := High(UInt64) shr (64 - Bits);
      J.Shift(Direction, jw64, jrT0, Bits);
      J.Move(jw64, JT1, JImm(Int64(Keep)));
      J.Alu(jaAnd, jw64, JT1, Target);
      J.Alu(jaOr, jw64, JT0, JT1);
    end;
    J.Move(jw64, Target, JT0);
    J.Alu(jaAdd, jw32, JMem(jrS1, 0), JImm(1));
  end;
  J.Jump(Done);
  J.Bind(Original);
  Result := Past;
end;

// Distinct VF destinations, with only non-trapping integer operations
// between transfers. All loads use one stable page and one unchanged base.
function TEECPU.JitEmitVFTransfers(B: PEEBlock; First: Integer; out Done: TJitLabel): Integer;
begin
  Result := 0;
  var Base := -1;
  var Offset := 0;
  var Bytes := 0;
  var Modified: Cardinal := 0;
  var SumAt := -1;
  var SumDest := -1;
  var Written: Cardinal := 0;
  var Last: Cardinal := 0;
  var Count := 0;
  var Past := First;
  var ControlWrite := False;
  for var K := First to Min(First + 23, B.Count - 1) do
  begin
    var I := B.Insts + K;
    if I.Flags <> 0 then
      Break;
    if (I.Handler = @TEECPU.OpCOP2) and (((I.Op shr 21) and 31) = 6)
      and (K = B.Count - 1) and (((I.Op shr 11) and 31) in [1..15]) then
    begin
      ControlWrite := True;
      Past := K;
      Break;
    end;
    var R: Integer;
    if (I.Handler = @TEECPU.OpCOP2) and (((I.Op shr 21) and 31) = 5) then
      R := (I.Op shr 11) and 31
    else if I.Handler = @TEECPU.OpLQC2 then
    begin
      R := (I.Op shr 16) and 31;
      if (Modified and (Cardinal(1) shl I.S)) <> 0 then
        Break;
      if Base < 0 then
      begin
        Base := I.S;
        Offset := Integer(I.Imm);
      end;
      if (Base <> I.S) or (Integer(I.Imm) <> Offset + Bytes) then
        Break;
    end
    else if ((I.Handler = @TEECPU.OpADD) or (I.Handler = @TEECPU.OpADDI))
      and (SumAt < 0) and (Count > 0) and (Bytes = 0) then
    begin
      // Only a sum of unchanged GPRs can be checked before the first
      // transfer. Delay its write until the original instruction.
      if (Modified and (Cardinal(1) shl I.S)) <> 0 then
        Break;
      if I.Handler = @TEECPU.OpADD then
      begin
        if (Modified and (Cardinal(1) shl I.T)) <> 0 then
          Break;
        SumDest := I.D;
      end
      else
        SumDest := I.T;
      if (SumDest <= 0) or (SumDest >= 32) then
        Break;
      SumAt := K;
      Continue;
    end
    else if (I.Handler = @TEECPU.OpMMIKernel) or (I.Handler = @TEECPU.OpADDU)
      or (I.Handler = @TEECPU.OpSLL) or (I.Handler = @TEECPU.OpSRL) or (I.Handler = @TEECPU.OpDSRL)
      or (FMMIKernels and (I.Handler = @TEECPU.OpMMI) and ((I.Op and $3F) = $09) and (I.Sa = 28)) then
    begin
      if I.D < 32 then
        Modified := Modified or (Cardinal(1) shl I.D);
      Continue;
    end
    else if (I.Handler = @TEECPU.OpANDI) or (I.Handler = @TEECPU.OpADDIU) then
    begin
      if I.T < 32 then
        Modified := Modified or (Cardinal(1) shl I.T);
      Continue;
    end
    else
      Break;
    if (R = 0) or (Written and (Cardinal(1) shl R) <> 0) then
      Break;
    if I.Handler = @TEECPU.OpLQC2 then
      Inc(Bytes, 16);
    Last := Cardinal(1) shl R;
    Written := Written or Last;
    Inc(Count);
    Past := K + 1;
  end;
  // A register pair already amortizes the first probe. For memory
  // transfers also cover the cost of checking the mapped page.
  if (Count < 2) or ((Count < 4) and (Bytes <> 0)) then
    Exit;
  var J := FJit;
  var Original := J.NewLabel;
  Done := J.NewLabel;
  if SumAt >= Past then
    SumAt := -1;
  if SumAt >= 0 then
  begin
    var Add := B.Insts + SumAt;
    J.Move(jw32, JS2, JMem(jrSelf, EEJitOff.GPR + Add.S * SizeOf(TPS2Reg128)));
    J.SignExtend(jw32, jrS2);
    if Add.Handler = @TEECPU.OpADD then
    begin
      J.Move(jw32, JT0, JMem(jrSelf, EEJitOff.GPR + Add.T * SizeOf(TPS2Reg128)));
      J.SignExtend(jw32, jrT0);
      J.Alu(jaAdd, jw64, JS2, JT0);
    end
    else
      J.Alu(jaAdd, jw64, JS2, JImm(Int64(Integer(Add.Imm))));
    J.Move(jw64, JT0, JS2);
    J.SignExtend(jw32, jrT0);
    J.Branch(jcNe, jw64, JS2, JT0, Original);
  end;
  if Bytes = 0 then
  begin
    J.Call(@TEECPU.BeginVFRegisters, [JSelf]);
    J.BranchTest(jcEq, jw8, JT0, JT0, Original);
  end
  else
  begin
    if (SumAt >= 0) and (Base = SumDest) then
      J.Call(@TEECPU.BeginVFAddress, [JSelf, JS2, JImm(Offset), JImm(Bytes)])
    else
      J.Call(@TEECPU.BeginVFTransfers, [JSelf, JImm(Base), JImm(Offset), JImm(Bytes)]);
    J.BranchTest(jcEq, jw64, JT0, JT0, Original);
    J.Move(jw64, JS0, JT0);
  end;
  J.Move(jw64, JS1, JImm(Int64(NativeUInt(@FCop2.VF[0]))));
  var Shadow := FCop2.VFTransferShadow;
  var Delta := 0;
  if Shadow <> nil then
  begin
    Delta := Integer(NativeInt(Shadow) - NativeInt(@FCop2.VF[0]));
    // Only a trailing control write observes the final transfer.
    J.Move(jw32, JS3, JImm(Count - 1 + Ord(ControlWrite)));
  end;
  var Registers := Default(TEEJitRegisters);
  for var K := First to Past - 1 do
  begin
    var I := B.Insts + K;
    if K = SumAt then
    begin
      J.Move(jw64, JMem(jrSelf, EEJitOff.GPR + SumDest * SizeOf(TPS2Reg128)), JS2);
      Continue;
    end;
    var From: TJitReg;
    var At, R: Integer;
    if I.Handler = @TEECPU.OpLQC2 then
    begin
      From := jrS0;
      At := Integer(I.Imm) - Offset;
      R := (I.Op shr 16) and 31;
    end
    else if I.Handler = @TEECPU.OpCOP2 then
    begin
      From := jrSelf;
      At := EEJitOff.GPR + I.T * SizeOf(TPS2Reg128);
      R := (I.Op shr 11) and 31;
    end
    else
    begin
      var Stop: TJitLabel := -1;
      var Fallback: TEEJitFallback;
      if not JitEmitOwn(I, Stop, Registers, 0, Fallback) or (Stop >= 0) then
        raise Exception.Create('Unexpected instruction in VF transfers');
      Continue;
    end;
    J.VectorLoad(jv0, JMem(From, At));
    J.VectorStore(JMem(jrS1, R * 16), jv0);
    if (Shadow <> nil) and (ControlWrite or (K < Past - 1)) then
    begin
      // Each destination occurs once. Compare the incoming bits directly,
      // including signed zero and NaN payloads, before replacing the shadow.
      var Previous := JMem(jrS1, Delta + R * 16);
      J.VectorLoad(jv1, Previous);
      J.EmitX64Bytes([$66, $0F, $76, $C8]); // pcmpeqd xmm1, xmm0
      J.VectorStore(Previous, jv0);
      J.VectorMask(jvmSign, jrT0, jv1);
      // Only a four-lane match carries into bit four.
      J.Alu(jaAdd, jw32, JT0, JImm(1));
      J.Shift(jsShr, jw32, jrT0, 4);
      J.Alu(jaSub, jw32, JS3, JT0);
    end;
  end;
  if ControlWrite then
  begin
    if Shadow <> nil then
    begin
      FCop2.EmitVFChanges(J, Count + 1, 0);
      // Only a plain VI1..15 write is admitted. Every VF has now
      // been observed, including the last one before the control write.
      var Control := B.Insts + Past;
      var Index := Integer((Control.Op shr 11) and 31);
      J.Move(jw32, JT0, JMem(jrSelf, EEJitOff.GPR + Control.T * SizeOf(TPS2Reg128)));
      J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
      J.Move(jw32, JMem(jrS1, Integer(NativeInt(@FCop2.VI[Index]) - NativeInt(@FCop2.VF[0]))), JT0);
    end
    else
      J.Call(@TEECPU.EndVFControl, [JSelf, JImm(Written), JImm(Count), JImm(Int64(NativeUInt(B.Insts + Past)))]);
    Inc(Past);
  end
  else if Shadow <> nil then
    FCop2.EmitVFChanges(J, Count, Last)
  else
    J.Call(@TEECPU.EndVFTransfers, [JSelf, JImm(Written xor Last), JImm(Last), JImm(Count)]);
  J.Jump(Done);
  J.Bind(Original);
  Result := Past;
end;
{$ENDIF}

// The original macro handlers remain the fallbacks for a running VU0.
// The batch tests the same exit flag after every retired operation.
function TEECPU.JitEmitMacroBatch(B: PEEBlock; First: Integer; const Stops: TArray<TJitLabel>; out Done: TJitLabel): Integer;
var
  Ops: array[0..31] of Cardinal;
  Positions: array[0..31] of Integer;
  Count: Integer;
  Target: Pointer;
  Running: PBoolean;
begin
  Result := 0;
  var Available := 0;
  for var K := First to B.Count - 1 do
  begin
    var I := B.Insts + K;
    if (Available = Length(Ops)) or (I.Flags <> 0) then
      Break;
    // A plain NOP consumes a guest cycle but cannot observe the VU.
    if (I.Op = 0) and (I.Handler = @TEECPU.OpNOP) then
      Continue;
    if (I.Handler <> @TEECPU.OpCOP2) or ((I.Op and $02000000) = 0) then
      Break;
    Positions[Available] := K;
    Ops[Available] := I.Op;
    Inc(Available);
  end;
  if Available < 4 then
    Exit;
  var Routine := FCop2.MacroBatchRoutine(Slice(Ops, Available), Count, Target, Running);
  if Routine = nil then
    Exit;
  var J := FJit;
  var O := EEJitOff;
  var Original := J.NewLabel;
  Done := J.NewLabel;
  J.Move(jw64, JT1, JImm(Int64(NativeUInt(Running))));
  J.Branch(jcNe, jw8, JMem(jrT1, 0), JImm(0), Original);
  J.Call(Routine, [JImm(Int64(NativeUInt(Target))), JAddr(jrSelf, O.ExitRequest)]);
  J.BranchTest(jcEq, jw32, JT0, JT0, Done);
  J.Move(jw8, JMem(jrSelf, O.Stop), JImm(StopLeave));
  // Map the retired macro count back to the original EE instruction.
  for var K := 0 to Count - 1 do
    Stops[Positions[K]] := J.NewLabel;
  for var K := 1 to Count - 1 do
    J.Branch(jcEq, jw32, JT0, JImm(K), Stops[Positions[K - 1]]);
  J.Jump(Stops[Positions[Count - 1]]);
  J.Bind(Original);
  Result := Positions[Count - 1] + 1;
end;

function TEECPU.JitCompile(B: PEEBlock): Pointer;

  // Both branch outcomes can have their own copy of an inline slot.
  // No handler, exception, exit or register mapping change may intervene.
  function SimpleSlot(I: PEEInst): Boolean;
  begin
    var H := I.Handler;
    Result := (I.Flags = IFSlot) and ((H = @TEECPU.OpNOP) or (H = @TEECPU.OpLUI)
      or (H = @TEECPU.OpADDIU) or (H = @TEECPU.OpDADDIU) or (H = @TEECPU.OpADDU)
      or (H = @TEECPU.OpDADDU) or (H = @TEECPU.OpSUBU) or (H = @TEECPU.OpDSUBU)
      or (H = @TEECPU.OpANDI) or (H = @TEECPU.OpORI) or (H = @TEECPU.OpXORI)
      or (H = @TEECPU.OpAND) or (H = @TEECPU.OpOR) or (H = @TEECPU.OpXOR)
      or (H = @TEECPU.OpSLL) or (H = @TEECPU.OpSRL) or (H = @TEECPU.OpSRA));
  end;

begin
  Result := nil;
  if FJit = nil then
  begin
    // (No backend, or no memory for one: the blocks stay interpreted.)
    if FJitFailed then
      Exit;
    FJit := CreateJitAsm(EEJitBufferSize, True);
    if FJit = nil then
    begin
      FJitFailed := True;
      Exit;
    end;
    // (The registers first: what most instructions read and write.)
    FJit.AddWindow(EEJitOff.GPR);
  end;
  if not FJit.Room(8192 + B.Count * 512) then
  begin
    FJitFull := True;
    Exit;
  end;
  if FJitChainDispatch = nil then
    JitEmitChainDispatch;
  var J := FJit;
  var O := EEJitOff;
  Inc(FJitCompiles);
  J.ForgetLabels;
  J.Align(16);
  Result := J.Here;
  J.Enter;
  // The clock address is fixed for the native invocation. The context
  // role is otherwise needed only for the ordinal on the stop tail.
  J.Move(jw64, JCtx, JImm(Int64(NativeUInt(Now))));
  // The read table is allocated for the lifetime of this CPU. Remapping
  // changes its entries in place, including while native blocks are linked.
  if J.Has(jrS4) then
    J.Move(jw64, JS4, JMem(jrSelf, O.ReadMap));
  // A stop leaves through JitStop or the skip edge, both of which clear
  // it. Chained entries already have a clear stop code.
  J.Move(jw8, JMem(jrSelf, O.Stop), JImm(0));
  B.NativeInner := J.Here;
  var Registers := Default(TEEJitRegisters);
  var Kept: Cardinal := 0;
  B.CarriedKey := JitCarriedRegisters(B, Registers, Kept);
  var Carried := B.CarriedKey <> 0;
  if Carried then
  begin
    EEJitTransferRegisters(J, Registers, Kept, True);
    B.NativeCarried := J.Here;
  end;
  var Last := B.Insts + (B.Count - 1);
  var Jump := False;
  var FallThrough: TJitLabel := -1;
  if (Last.Flags and IFSlot) <> 0 then
  begin
    // BranchTaken is first read in the delay slot. An ordinary integer
    // branch always defines it, even when the branch is not taken.
    var Defined := False;
    if (B.Count >= 2) and (B.Insts[B.Count - 2].Flags = IFBranch) then
    begin
      var H := B.Insts[B.Count - 2].Handler;
      Jump := (H = @TEECPU.OpJ) or (H = @TEECPU.OpJAL) or (H = @TEECPU.OpJR) or (H = @TEECPU.OpJALR);
      Defined := Jump or (H = @TEECPU.OpBEQ) or (H = @TEECPU.OpBNE) or (H = @TEECPU.OpBLEZ)
        or (H = @TEECPU.OpBGTZ) or (H = @TEECPU.OpBLTZ) or (H = @TEECPU.OpBGEZ);
      if Defined and not Jump and SimpleSlot(Last) then
        FallThrough := J.NewLabel;
    end;
    if not Defined then
      J.Move(jw8, JMem(jrSelf, O.BranchTaken), JImm(0));
  end;
  var Stops: TArray<TJitLabel>;
  var Fallbacks: TArray<TEEJitFallback>;
  SetLength(Stops, B.Count);
  SetLength(Fallbacks, B.Count);
  for var K := 0 to B.Count - 1 do
    Stops[K] := -1;
  var MacroPast := 0;
  var MacroDone: TJitLabel;
  var RunPast := 0;
  var Dirty: Cardinal := 0;
  if Carried then
  begin
    RunPast := B.Count;
    // A carried entry can arrive with any kept home already dirty.
    Dirty := Kept;
  end;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  var EmittedPast := 0;
  var MappedPast := 0;
  var MappedDone: TJitLabel;
  var FloatEnabled := not FJitDiagnostics and (J.VectorKeepCount > 0)
    and PS2VectorAVX512 and HostWaveInstructions;
  var ExtendedRegisterRuns := not FJitDiagnostics;
  if FloatEnabled then
  begin
    // Keep the established mapped-region discovery boundaries in blocks
    // containing a possible long mapped COP1 span.
    var FloatSpan := 0;
    for var K := 0 to B.Count - 1 do
    begin
      var Inst := B.Insts + K;
      var Op := Inst.Op;
      var Major := Op shr 26;
      if (Inst.Flags = 0) and ((Major in [$31, $39]) or (((Op shr 21) = $230) and ((Op and 63) <= 2))) then
      begin
        Inc(FloatSpan);
        if (Major = $39) and (FloatSpan >= 48) then
        begin
          ExtendedRegisterRuns := False;
          Break;
        end;
      end
      else
        FloatSpan := 0;
    end;
  end;
{$ELSE}
  var ExtendedRegisterRuns := False;
{$ENDIF}
  for var K := 0 to B.Count - 1 do
  begin
    if (MacroPast <> 0) and (K = MacroPast) then
    begin
      J.Bind(MacroDone);
      MacroPast := 0;
    end;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    if (MappedPast <> 0) and (K = MappedPast) then
    begin
      // The fallback's retained GPRs are not live on the accepted edge.
      EEJitTransferRegisters(J, Registers, Dirty, False);
      Registers := Default(TEEJitRegisters);
      Dirty := 0;
      Kept := 0;
      RunPast := K;
      J.Bind(MappedDone);
      MappedPast := 0;
    end;
    if K < EmittedPast then
      Continue;
{$ENDIF}
    if K = RunPast then
    begin
      EEJitTransferRegisters(J, Registers, Dirty, False);
      Registers := Default(TEEJitRegisters);
      Dirty := 0;
      Kept := 0;
      RunPast := K + 1;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      if not FJitDiagnostics and (MappedPast = 0) and (MacroPast = 0)
        and (B.Insts[K].Handler = @TEECPU.OpCOP2) and JitReadVFPair(B, K) then
      begin
        EmittedPast := K + 3;
        RunPast := EmittedPast;
        Continue;
      end;
      if not FJitDiagnostics and (MappedPast = 0) and (MacroPast = 0)
        and ((B.Insts[K].Handler = @TEECPU.OpLQC2) or (B.Insts[K].Handler = @TEECPU.OpCOP2)) then
        MappedPast := JitEmitVFTransfers(B, K, MappedDone);
      if not FJitDiagnostics and (MappedPast = 0) and (MacroPast = 0) and J.Has(jrS4)
        and ((B.Insts[K].Handler = @TEECPU.OpSDL) or (B.Insts[K].Handler = @TEECPU.OpSDR)) then
        MappedPast := JitEmitStoreSpan(B, K, MappedDone);
      if FloatEnabled and (MappedPast = 0) then
      begin
        var Plan := JitMappedFloatPlan(B, K, MappedPast);
        if Plan <> nil then
        begin
          MappedDone := J.NewLabel;
          if Length(Plan.Stages) = 0 then
            J.Call(@TEECPU.RunMappedFloatRegion, [JSelf, JImm(Int64(NativeUInt(Plan)))])
          else
            J.Call(@TEECPU.RunStagedFloatRegion, [JSelf, JImm(Int64(NativeUInt(Plan)))]);
          J.BranchTest(jcNe, jw8, JT0, JT0, MappedDone);
        end;
      end;
      if not FJitDiagnostics then
      begin
        var Reads, Writes: array[TPS2RegIndex] of Integer;
        FillChar(Reads, SizeOf(Reads), 0);
        FillChar(Writes, SizeOf(Writes), 0);
        var Past := K;
        var A, C, Dest: Integer;
        var Limit := B.Count;
        if MappedPast <> 0 then
          Limit := MappedPast;
        while (Past < Limit) and JitRegisterAccess(B.Insts + Past, A, C, Dest, ExtendedRegisterRuns) do
        begin
          if A > 0 then
            Inc(Reads[A]);
          if C > 0 then
            Inc(Reads[C]);
          if Dest > 0 then
            Inc(Writes[Dest]);
          Inc(Past);
        end;
        RunPast := Max(Past, RunPast);
        if Past - K >= 4 then
          for var Host := jrS0 to jrS3 do
          begin
            var Best := 0;
            var Gain := 1;
            for var R := 1 to 31 do
              if Registers[R] = jrSelf then
              begin
                // One load at entry and one writeback if written. Choose
                // only registers whose ordinary references amortize both.
                var Saving := Reads[R] + Writes[R] - 1 - Ord(Writes[R] <> 0);
                if Saving > Gain then
                begin
                  Best := R;
                  Gain := Saving;
                end;
              end;
            if Best = 0 then
              Break;
            Registers[Best] := Host;
            Kept := Kept or (Cardinal(1) shl Best);
          end;
        EEJitTransferRegisters(J, Registers, Kept, True);
      end;
{$ENDIF}
    end;
    var I := B.Insts + K;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    if FloatEnabled and ((Kept = 0) or ExtendedRegisterRuns) and ((I.Op shr 21) = $230) and ((I.Op and 63) <= 2) then
    begin
      EmittedPast := JitEmitFloatRegion(B, K);
      if EmittedPast > K then
      begin
        RunPast := Max(RunPast, EmittedPast);
        Continue;
      end;
    end;
{$ENDIF}
    if not FJitDiagnostics and (Kept = 0) and (MacroPast = 0)
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      and (MappedPast = 0)
{$ENDIF}
      and (I.Handler = @TEECPU.OpCOP2) and ((I.Op and $02000000) <> 0) then
      MacroPast := JitEmitMacroBatch(B, K, Stops, MacroDone);
    var Other: TJitLabel := -1;
    if K = B.Count - 2 then
      Other := FallThrough;
    if not JitEmitOwn(I, Stops[K], Registers, Dirty, Fallbacks[K], Other) then
    begin
      if Stops[K] < 0 then
        Stops[K] := J.NewLabel;
      // A COP2 macro operation the coprocessor has as code: called at once
      // while no micro program runs (else the handler waits for it), then
      // the handler's check of an exit request.
      var Routine: Pointer := nil;
      var Target: Pointer;
      var Running: PBoolean;
      if ((I.Op shr 26) = $12) and ((I.Op and $02000000) <> 0) then
        Routine := FCop2.MacroRoutine(I.Op, Target, Running);
      var Done := J.NewLabel;
      var Handler := J.NewLabel;
      var Direct := False;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
      // Only a single macro with no live EE register allocation can lend
      // the frame to VU0. Keep the existing handler and precise stop exit.
      if (I.Op shr 25 = $25) and not FJitDiagnostics and (Kept = 0)
        and (MappedPast = 0) and (MacroPast = 0) then
        Direct := FCop2.EmitIdleMacro(J, I.Op, Routine <> nil, Handler);
{$ENDIF}
      if Direct or (Routine <> nil) then
      begin
        if not Direct then
        begin
          J.Move(jw64, JT1, JImm(Int64(NativeUInt(Running))));
          J.Move(jw8, JT0, JMem(jrT1, 0));
          J.BranchTest(jcNe, jw8, JT0, JT0, Handler);
          J.Call(Routine, [JImm(Int64(NativeUInt(Target)))]);
        end;
        J.Move(jw8, JT0, JMem(jrSelf, O.ExitRequest));
        J.BranchTest(jcEq, jw8, JT0, JT0, Done);
        J.Move(jw8, JMem(jrSelf, O.Stop), JImm(StopLeave));
        J.Jump(Stops[K]);
        J.Bind(Handler);
      end;
      J.Move(jw64, JT1, JImm(Int64(NativeUInt(I))));
      J.Call(I.Handler, [JSelf, JT1]);
      J.BranchTest(jcNe, jw8, JT0, JT0, Stops[K]);
      J.Bind(Done);
    end;
    if Kept <> 0 then
    begin
      var A, C, Dest: Integer;
      if JitRegisterAccess(I, A, C, Dest, ExtendedRegisterRuns) and (Dest > 0) and (Registers[Dest] <> jrSelf) then
        Dirty := Dirty or (Cardinal(1) shl Dest);
    end;
  end;
  if not Carried then
    EEJitTransferRegisters(J, Registers, Dirty, False);
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if MappedPast <> 0 then
    J.Bind(MappedDone);
{$ENDIF}
  if MacroPast <> 0 then
    J.Bind(MacroDone);
  // A jump followed by an ordinary non-stopping instruction has no
  // fallthrough edge. A branch in the slot can still replace the target.
  var TakenOnly := Jump and (Last.Flags = IFSlot) and (Stops[B.Count - 1] < 0);
  var NotTaken := J.NewLabel;
  if (Last.Flags and IFSlot) <> 0 then
  begin
    if FallThrough >= 0 then
      J.Move(jw32, JT0, JImm(Int64(Integer(B.Insts[B.Count - 2].Imm))))
    else
    begin
      if not TakenOnly then
      begin
        J.Move(jw8, JT0, JMem(jrSelf, O.BranchTaken));
        J.BranchTest(jcEq, jw8, JT0, JT0, NotTaken);
      end;
      J.Move(jw32, JT0, JMem(jrSelf, O.BranchTarget));
    end;
    J.Move(jw32, JMem(jrSelf, O.PC), JT0);
    JitEmitChain(B, 0, Registers, Kept);
  end;
  var Skipped: TJitLabel := -1;
  if not TakenOnly then
  begin
    J.Bind(NotTaken);
    if FallThrough >= 0 then
    begin
      J.Bind(FallThrough);
      J.Move(jw8, JMem(jrSelf, O.BranchTaken), JImm(0));
      var Emitted := JitEmitOwn(Last, Stops[B.Count - 1], Registers, Dirty, Fallbacks[B.Count - 1]);
      Assert(Emitted and (Stops[B.Count - 1] < 0));
    end;
    J.Move(jw32, JT0, JImm(Int64(Integer(Last.Addr + 4))));
    J.Move(jw32, JMem(jrSelf, O.PC), JT0);
    if not Carried and (B.Count >= 2) and ((Last.Flags and IFSlot) <> 0)
      and ((B.Insts[B.Count - 2].Flags and (IFLikely or IFSlot)) = IFLikely) then
      Skipped := J.NewLabel;
    JitEmitChain(B, 1, Registers, Kept, Skipped);
  end;
  // Keep the mapped accesses contiguous. Each cold edge spills the dirty
  // registers from before its instruction. A returning handler can change
  // any register; a stopping one leaves them in their canonical homes.
  for var K := 0 to B.Count - 1 do
  begin
    var Site: PEEJitFallback := @Fallbacks[K];
    if Site.Inst = nil then
      Continue;
    J.Bind(Site.Slow);
    EEJitTransferRegisters(J, Site.Registers, Site.Dirty, False);
    J.Move(jw64, JT1, JImm(Int64(NativeUInt(Site.Inst))));
    J.Call(Site.Inst.Handler, [JSelf, JT1]);
    J.BranchTest(jcNe, jw8, JT0, JT0, Stops[K]);
    EEJitTransferRegisters(J, Site.Registers, $FFFFFFFF, True);
    J.Jump(Site.Resume);
  end;
  // Emit only the stops reached by the instructions above. The ordinal
  // survives JitStop in the otherwise unused, callee-saved context role.
  var StopTail := J.NewLabel;
  for var K := 0 to B.Count - 1 do
  begin
    if (Stops[K] < 0) or not J.LabelPending(Stops[K]) then
      Continue;
    J.Bind(Stops[K]);
    // A likely branch skipping its slot can still continue in native code.
    // Charge just the instructions actually executed. Keep nested branches
    // and exceptional exits on the general path.
    if (Skipped >= 0) and (K = B.Count - 2) then
    begin
      var Other := J.NewLabel;
      J.Move(jw8, JT0, JMem(jrSelf, O.Stop));
      J.Branch(jcNe, jw32, JT0, JImm(StopSkip), Other);
      J.Move(jw8, JMem(jrSelf, O.Stop), JImm(0));
      J.Move(jw32, JT0, JImm(Int64(Integer(Last.Addr + 4))));
      J.Move(jw32, JMem(jrSelf, O.PC), JT0);
      J.Jump(Skipped);
      J.Bind(Other);
    end;
    J.Move(jw64, JT1, JImm(Int64(NativeUInt(B.Insts + K))));
    J.Move(jw64, JCtx, JImm(K + 1));
    J.Jump(StopTail);
  end;
  if J.LabelPending(StopTail) then
  begin
    J.Bind(StopTail);
    J.Call(@TEECPU.JitStop, [JSelf, JT1]);
    J.Move(jw64, JT1, JImm(Int64(NativeUInt(B))));
    J.Move(jw64, JMem(jrSelf, O.JitLast), JT1);
    J.Leave(JCtx);
  end;
  J.ForgetLabels;
  J.Flush;
end;

// After B's last instruction, the PC (S.PC) in T0: B's time counted, on into
// the code of the block RunBlocks would run next, the one in B.Chain[K]
// (JitLink finds and learns it), as long as RunBlocks would go on to it with
// nothing else to do first; else back to RunBlocks (all counted: 0).
// Entered from an already completed native block, with its exit record in
// T1 and the next guest PC in T0. The three continuations belong to that
// block, so its final native jump retains the original prediction site.
procedure TEECPU.JitEmitChainDispatch;
begin
  var J := FJit;
  var O := EEJitOff;
  J.ForgetLabels;
  J.Align(16);
  FJitChainDispatch := J.Here;
  var Link := J.NewLabel;
  var Found := J.NewLabel;
  var Denied := J.NewLabel;
  J.Move(jw64, JT2, JT1);
  for var I := 0 to High(TEEChainTargets) do
  begin
    J.Move(jw64, JT3, JMem(jrT1, 0));
    J.BranchTest(jcEq, jw64, JT3, JT3, Link);
    J.Branch(jcEq, jw32, JMem(jrT3, O.BPC), JT0, Found);
    if I < High(TEEChainTargets) then
      J.Alu(jaAdd, jw64, JT1, JImm(SizeOf(TEEChainTarget)));
  end;
  J.Bind(Link);
  J.JumpIndirect(JMem(jrT2, Integer(NativeUInt(@PEEChainExit(nil).Link))));
  J.Bind(Found);
  J.Move(jw64, JT4, JMem(jrT3, O.BGenPtr));
  J.Move(jw32, JT4, JMem(jrT4, 0));
  J.Branch(jcNe, jw32, JT4, JMem(jrT3, O.BGen), Link);
  J.Move(jw64, JT4, JMem(jrT3, O.BGenPtr2));
  J.Move(jw32, JT4, JMem(jrT4, 0));
  J.Branch(jcNe, jw32, JT4, JMem(jrT3, O.BGen2), Link);
  J.Move(jw8, JT4, JMem(jrT1, Integer(NativeUInt(@PEEChainTarget(nil).Allowed))));
  J.BranchTest(jcEq, jw8, JT4, JT4, Denied);
  J.JumpIndirect(JMem(jrT2, Integer(NativeUInt(@PEEChainExit(nil).Checked))));
  J.Bind(Denied);
  J.JumpIndirect(JMem(jrT2, Integer(NativeUInt(@PEEChainExit(nil).Back))));
  J.ForgetLabels;
  J.Flush;
end;

procedure TEECPU.JitEmitChain(B: PEEBlock; K: Integer; const Registers: TEEJitRegisters; Kept: Cardinal; Skipped: TJitLabel);
begin
  var J := FJit;
  var O := EEJitOff;
  var Again := J.NewLabel;
  var Link := J.NewLabel;
  var Back := J.NewLabel;
  var Alternatives := J.NewLabel;
  // (The time counters are where the constructor was given them: their
  // addresses as constants.)
  J.Alu(jaAdd, jw64, JMem(jrCtx, 0), JImm(B.Count));
  J.Alu(jaAdd, jw64, JMem(jrSelf, O.Executed), JImm(B.Count));
  if Skipped >= 0 then
  begin
    var Counted := J.NewLabel;
    J.Jump(Counted);
    J.Bind(Skipped);
    J.Alu(jaAdd, jw64, JMem(jrCtx, 0), JImm(B.Count - 1));
    J.Alu(jaAdd, jw64, JMem(jrSelf, O.Executed), JImm(B.Count - 1));
    J.Bind(Counted);
  end;
  if (K = 0) and (B.ScanKind <> 0) and not FJitDiagnostics then
  begin
    // The scan retires canonical GPRs. The existing carried link must see
    // those results, even when the scan refused or stopped at a deadline.
    if B.CarriedKey <> 0 then
      EEJitTransferRegisters(J, Registers, Kept, False);
    J.Move(jw64, JT1, JImm(Int64(NativeUInt(B))));
    J.Call(@TEECPU.JitPrefixScan, [JSelf, JT1]);
    if B.CarriedKey <> 0 then
      EEJitTransferRegisters(J, Registers, Kept, True);
    J.Move(jw32, JT0, JMem(jrSelf, O.PC));
  end;
  // Both counter addresses are fixed for this native invocation. Keep
  // reading the live deadline, but address nearby counters through Now.
  var DeadlineOffset: Int64 := Int64(NativeUInt(Deadline)) - Int64(NativeUInt(Now));
  if (DeadlineOffset >= Low(Integer)) and (DeadlineOffset <= High(Integer)) then
    J.Move(jw64, JT2, JMem(jrCtx, Integer(DeadlineOffset)))
  else
  begin
    J.Move(jw64, JT2, JImm(Int64(NativeUInt(Deadline))));
    J.Move(jw64, JT2, JMem(jrT2, 0));
  end;
  J.Branch(jcGe, jw64, JMem(jrCtx, 0), JT2, Back);
  if O.Attention then
  begin
    J.Move(jw32, JT2, JMem(jrSelf, O.IntPending));
    J.BranchTest(jcNe, jw32, JT2, JT2, Back);
  end
  else
    for var Flag in [O.IntPending, O.ExitRequest, O.JitFull, O.JitResetPending] do
    begin
      J.Move(jw8, JT2, JMem(jrSelf, Flag));
      J.BranchTest(jcNe, jw8, JT2, JT2, Back);
    end;
  // (Diagnostics see each block in RunBlocks: code made while they are on,
  // see RunBlocks.)
  if FJitDiagnostics then
    for var Diagnostic in [O.WatchPtr, O.BlockProfile] do
    begin
      J.Move(jw64, JT2, JMem(jrSelf, Diagnostic));
      J.BranchTest(jcNe, jw64, JT2, JT2, Back);
    end;
  J.Bind(Again);
  J.Move(jw64, JT3, JImm(Int64(NativeUInt(@B.Chain[K]))));
  J.Move(jw64, JT3, JMem(jrT3, 0));
  J.BranchTest(jcEq, jw64, JT3, JT3, Alternatives);
  J.Branch(jcNe, jw32, JMem(jrT3, O.BPC), JT0, Alternatives);
  // The primary link has a single code generation. Check both in the shared dispatcher.
  J.Move(jw64, JT4, JMem(jrT3, O.BGenPtr));
  J.Move(jw32, JT4, JMem(jrT4, 0));
  J.Branch(jcNe, jw32, JT4, JMem(jrT3, O.BGen), Link);
  B.ChainExits[K].Checked := J.Here;
  // RunBlocks's PC history.
  J.Move(jw32, JT5, JMem(jrSelf, O.HistoryPos));
  J.Alu(jaAnd, jw32, JT5, JImm(15));
  J.StoreIndexedWord(jrSelf, jrT5, jrT0, O.History);
  J.Alu(jaAdd, jw32, JMem(jrSelf, O.HistoryPos), JImm(1));
  if B.CarriedKey <> 0 then
  begin
    var Canonical := J.NewLabel;
    J.Branch(jcNe, jw32, JMem(jrT3, O.BCarriedKey), JImm(B.CarriedKey), Canonical);
    J.JumpIndirect(JMem(jrT3, O.BCarried));
    J.Bind(Canonical);
    EEJitTransferRegisters(J, Registers, Kept, False);
  end;
  J.JumpIndirect(JMem(jrT3, O.BInner));
  J.Bind(Link);
  B.ChainExits[K].Link := J.Here;
  if B.CarriedKey <> 0 then
    EEJitTransferRegisters(J, Registers, Kept, False);
  J.Move(jw64, JT1, JImm(Int64(NativeUInt(B))));
  J.Call(@TEECPU.JitLink, [JSelf, JT1, JImm(K)]);
  if B.CarriedKey <> 0 then
    EEJitTransferRegisters(J, Registers, Kept, True);
  J.BranchTest(jcEq, jw64, JT0, JT0, Back);
  J.Move(jw32, JT0, JMem(jrSelf, O.PC));
  J.Jump(Again);
  J.Bind(Back);
  B.ChainExits[K].Back := J.Here;
  if B.CarriedKey <> 0 then
    EEJitTransferRegisters(J, Registers, Kept, False);
  J.Move(jw64, JT1, JImm(Int64(NativeUInt(B))));
  J.Move(jw64, JMem(jrSelf, O.JitLast), JT1);
  J.Leave(JImm(0));
  J.Bind(Alternatives);
  J.Move(jw64, JT1, JImm(Int64(NativeUInt(@B.ChainExits[K]))));
  J.Move(jw64, JT4, JImm(Int64(NativeUInt(FJitChainDispatch))));
  J.JumpIndirect(JT4);
end;

// The compiled block at S.PC for B's exit K, learned into B.Chain[K] (as
// RunBlocks would find it: valid, its code made); nil: none (RunBlocks runs
// what comes next, as without chaining).
function TEECPU.JitLink(B: PEEBlock; K: Integer): Pointer;

  procedure Remember(Target: PEEBlock; Allowed: Boolean);
  begin
    if (Target = nil) or (Target.PC = 1) then
      Exit;
    var Slot := High(B.ChainExits[K].Targets);
    for var I := 0 to High(B.ChainExits[K].Targets) do
      if B.ChainExits[K].Targets[I].Target = Target then
      begin
        Slot := I;
        Break;
      end;
    for var I := Slot downto 1 do
      B.ChainExits[K].Targets[I] := B.ChainExits[K].Targets[I - 1];
    B.ChainExits[K].Targets[0].Target := Target;
    B.ChainExits[K].Targets[0].Allowed := Allowed;
  end;

begin
  Result := nil;
  var PC := S.PC;
  if ((PC and 3) <> 0) or (FReadMap[PC shr 12] = nil) then
    Exit;
  var Next := FindBlock(PC);
  if (Next = nil) or (Next.NativeInner = nil) then
    Exit;
  if Next.Spin or Next.Poll or (Next.CountKind <> 0) or PollsWith(B, Next) or PollsWith(Next, B) then
  begin
    Remember(Next, False);
    Exit;
  end;
  Result := Next;
  if B.Chain[K] = Next then
    Exit;
  // Refresh an existing additional target without duplicating it in the
  // primary slot. New successful links keep the original fast entry.
  for var I := 0 to High(B.ChainExits[K].Targets) do
    if B.ChainExits[K].Targets[I].Target = Next then
    begin
      Remember(Next, True);
      Exit;
    end;
  // A delay slot can reach a second page. Keep those targets on the
  // path that validates both counters before entering the native block.
  if Next.GenPtr <> Next.GenPtr2 then
  begin
    Remember(Next, True);
    Exit;
  end;
  Remember(B.Chain[K], True);
  B.Chain[K] := Next;
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
// CVT.S.W is the truncation of an exact signed integer. SAE retains the
// host status that the original integer-to-Double and bit extraction leave.
function EEJitWordToSingle(Value: Cardinal): Cardinal;
asm
        .NOFRAME
        vpxord  xmm0, xmm0, xmm0
  // vcvtsi2ss xmm0, xmm0, ecx, {rz-sae}
        db      $62, $F1, $7E, $78, $2A, $C1
        vmovd   eax, xmm0
        vzeroupper
end;

// Same exponent-zero and saturation cases as CVT.W.S. For the remaining
// normal inputs, truncation has the same exact value and precision effect.
function EEJitSingleToWord(Value: Cardinal): Cardinal;
asm
        .NOFRAME
        mov     eax, ecx
        shr     eax, 23
        and     eax, $FF
        cmp     eax, $9E
        jae     @@Saturate
        test    eax, eax
        jz      @@Done
        movd    xmm0, ecx
        cvttss2si eax, xmm0
        ret
@@Saturate:
        sar     ecx, 31
        mov     eax, $7FFFFFFF
        xor     eax, ecx
@@Done:
end;
{$ENDIF}

// Instruction I written out as host instructions doing what its handler does
// (registers by I.S, I.T, I.D as the handler takes them); False: not one of
// these. Stop: where the block stops after I (a likely branch not taken, or
// the handler of a slow access).
function TEECPU.JitEmitOwn(I: PEEInst; var Stop: TJitLabel; const Registers: TEEJitRegisters; Dirty: Cardinal;
  var Fallback: TEEJitFallback; FallThrough: TJitLabel): Boolean;
var
  J: TJitAsm;
  O: TEEJitOffsets;

  function G(R: Integer): TJitOp;
  begin
    if Registers[R] <> jrSelf then
      Result := JReg(Registers[R])
    else
      Result := JMem(jrSelf, O.GPR + R * SizeOf(TPS2Reg128));
  end;

  function GHi(R: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, O.GPR + R * SizeOf(TPS2Reg128) + 8);
  end;

  function Imm32: TJitOp;
  begin
    Result := JImm(Int64(Integer(I.Imm)));
  end;

  // GPR[R] := T0's low 32 bits sign-extended.
  procedure Put32(R: Integer);
  begin
    J.SignExtend(jw32, jrT0);
    J.Move(jw64, G(R), JT0);
  end;

  procedure Shift32(Op: TJitShift; VariableCount: Boolean = False);
  begin
    J.Move(jw32, JT0, G(I.T));
    if VariableCount then
    begin
      J.Move(jw32, JT1, G(I.S));
      J.ShiftVariable(Op, jw32, jrT0);
    end
    else if I.Sa <> 0 then
      J.Shift(Op, jw32, jrT0, I.Sa);
    Put32(I.D);
  end;

  procedure Shift64(Op: TJitShift; VariableCount: Boolean = False);
  begin
    J.Move(jw64, JT0, G(I.T));
    if VariableCount then
    begin
      J.Move(jw64, JT1, G(I.S));
      J.ShiftVariable(Op, jw64, jrT0);
    end
    else if I.Sa <> 0 then
      J.Shift(Op, jw64, jrT0, I.Sa);
    J.Move(jw64, G(I.D), JT0);
  end;

  procedure Arith32(Op: TJitAlu);
  begin
    J.Move(jw32, JT0, G(I.S));
    J.Alu(Op, jw32, JT0, G(I.T));
    Put32(I.D);
  end;

  procedure AddImmediate(W: TJitWidth);
  begin
    var Dst := Registers[I.T];
    if Dst = jrSelf then
      Dst := jrT0;
    if (Registers[I.S] <> jrSelf) and (I.Imm <> 0) then
      J.Move(jw64, JReg(Dst), JAddr(Registers[I.S], Integer(I.Imm)))
    else
    begin
      J.Move(W, JReg(Dst), G(I.S));
      if I.Imm <> 0 then
        J.Alu(jaAdd, W, JReg(Dst), Imm32);
    end;
    // ADDIU wraps at 32 bits even when the host formed a full address.
    if W = jw32 then
      J.SignExtend(jw32, Dst);
    if Registers[I.T] = jrSelf then
      J.Move(jw64, G(I.T), JReg(Dst));
  end;

  procedure Logic64(Op: TJitAlu; const Src: TJitOp; R: Integer);
  begin
    if Registers[R] <> jrSelf then
    begin
      if (Src.Kind <> okReg) or (Src.Reg <> Registers[R]) then
      begin
        J.Move(jw64, G(R), G(I.S));
        J.Alu(Op, jw64, G(R), Src);
        Exit;
      end;
      // The old destination is the right operand. Only a commutative
      // operation may update it directly with the left operand.
      if Op <> jaSub then
      begin
        J.Alu(Op, jw64, G(R), G(I.S));
        Exit;
      end;
    end;
    J.Move(jw64, JT0, G(I.S));
    J.Alu(Op, jw64, JT0, Src);
    J.Move(jw64, G(R), JT0);
  end;

  // GPR[R] := Ord(GPR[S] Cond B), 64-bit comparison.
  procedure SetIf(Cond: TJitCond; const B: TJitOp; R: Integer);
  begin
    var L := J.NewLabel;
    J.Move(jw64, JT1, G(I.S));
    J.Move(jw32, JT0, JImm(1));
    J.Branch(Cond, jw64, JT1, B, L);
    J.Move(jw32, JT0, JImm(0));
    J.Bind(L);
    J.Move(jw64, G(R), JT0);
  end;

  // FBranchTaken := GPR[S] Cond B; FBranchTarget := I.Imm.
  procedure BranchIf(Cond: TJitCond; const B: TJitOp);
  const
    Opposite: array[jcEq..jcGe] of TJitCond = (jcNe, jcEq, jcGe, jcGt, jcLe, jcLt);
  begin
    J.Move(jw32, JMem(jrSelf, O.BranchTarget), Imm32);
    J.Move(jw64, JT0, G(I.S));
    if FallThrough >= 0 then
    begin
      // Decide before the slot can overwrite a compared register.
      J.Branch(Opposite[Cond], jw64, JT0, B, FallThrough);
      J.Move(jw8, JMem(jrSelf, O.BranchTaken), JImm(1));
      Exit;
    end;
    var L := J.NewLabel;
    J.Move(jw32, JT1, JImm(1));
    J.Branch(Cond, jw64, JT0, B, L);
    J.Move(jw32, JT1, JImm(0));
    J.Bind(L);
    J.Move(jw8, JMem(jrSelf, O.BranchTaken), JT1);
  end;

  // A likely branch: taken (GPR[S] Cond B) as BranchIf; else the block
  // stops after it, skipping the delay slot.
  procedure BranchLikely(Cond: TJitCond; const B: TJitOp);
  begin
    var Taken := J.NewLabel;
    J.Move(jw64, JT0, G(I.S));
    J.Branch(Cond, jw64, JT0, B, Taken);
    J.Move(jw8, JMem(jrSelf, O.Stop), JImm(StopSkip));
    Stop := J.NewLabel;
    J.Jump(Stop);
    J.Bind(Taken);
    J.Move(jw8, JMem(jrSelf, O.BranchTaken), JImm(1));
    J.Move(jw32, JMem(jrSelf, O.BranchTarget), Imm32);
  end;

  // T2 := the host address of GPR[S] + Imm (masked by AddressMask) through
  // Map, T1 its page index; else to Slow (no page, or Align bits set).
  // Indexed loads keep the page in T2 and its byte offset in T0.
  procedure Address(Map: Integer; Align: Cardinal; AddressMask: Cardinal; Slow: TJitLabel; Indexed: Boolean = False);
  begin
    // Only the low word reaches the page index and byte offset.
    if (Registers[I.S] <> jrSelf) and (I.Imm <> 0) then
      J.Move(jw64, JT0, JAddr(Registers[I.S], Integer(I.Imm)))
    else
    begin
      J.Move(jw32, JT0, G(I.S));
      if I.Imm <> 0 then
        J.Alu(jaAdd, jw32, JT0, Imm32);
    end;
    if AddressMask <> $FFFFFFFF then
      J.Alu(jaAnd, jw32, JT0, JImm(Int64(Integer(AddressMask))));
    if Align <> 0 then
      J.BranchTest(jcNe, jw32, JT0, JImm(Align), Slow);
    J.Move(jw32, JT1, JT0);
    J.Shift(jsShr, jw32, jrT1, 12);
    if (Map = O.ReadMap) and J.Has(jrS4) then
      J.LoadIndexedPointer(jrT2, jrS4, jrT1)
    else
    begin
      J.Move(jw64, JT2, JMem(jrSelf, Map));
      J.LoadIndexedPointer(jrT2, jrT2, jrT1);
    end;
    J.BranchTest(jcEq, jw64, JT2, JT2, Slow);
    J.Alu(jaAnd, jw32, JT0, JImm($FFF));
    if not Indexed then
      J.Alu(jaAdd, jw64, JT2, JT0);
  end;

  procedure SlowCall(Slow, Done: TJitLabel);
  begin
    Stop := J.NewLabel;
    Fallback.Inst := I;
    Fallback.Slow := Slow;
    Fallback.Resume := Done;
    Fallback.Registers := Registers;
    Fallback.Dirty := Dirty;
    J.Bind(Done);
  end;

  procedure Load(W: TJitWidth; Sign: Boolean; Align: Cardinal);
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.ReadMap, Align, $FFFFFFFF, Slow, True);
    if Registers[I.T] <> jrSelf then
      J.LoadIndexed(W, Registers[I.T], jrT2, jrT0, Sign)
    else
    begin
      J.LoadIndexed(W, jrT0, jrT2, jrT0, Sign);
      J.Move(jw64, G(I.T), JT0);
    end;
    SlowCall(Slow, Done);
  end;

  // After a store through T2 (T1 its page index): its page's write
  // generation.
  procedure Generation;
  begin
    J.Move(jw64, JT2, JMem(jrSelf, O.GenMap));
    J.LoadIndexedPointer(jrT2, jrT2, jrT1);
    J.Alu(jaAdd, jw32, JMem(jrT2, 0), JImm(1));
  end;

  procedure Store(W: TJitWidth; Align: Cardinal);
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.WriteMap, Align, $FFFFFFFF, Slow);
    J.Move(W, JT3, G(I.T));
    J.Move(W, JMem(jrT2, 0), JT3);
    Generation;
    SlowCall(Slow, Done);
  end;

  // Store left/right reads and writes one aligned word or doubleword.
  // Use the handler for separate mappings, including read-only and device
  // pages, before reading any guest data or changing the generation.
  procedure MergeStore(W: TJitWidth; LastByte: Integer; Direction: TJitShift);
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.ReadMap, 0, $FFFFFFFF, Slow, True);
    J.Move(jw64, JT3, JMem(jrSelf, O.WriteMap));
    J.LoadIndexedPointer(jrT3, jrT3, jrT1);
    J.Branch(jcNe, jw64, JT2, JT3, Slow);
    J.Move(jw64, JT4, JMem(jrSelf, O.GenMap));
    J.LoadIndexedPointer(jrT4, jrT4, jrT1);
    J.BranchTest(jcEq, jw64, JT4, JT4, Slow);

    // T0 is the byte offset. Shift an all-ones value by the same count
    // as the source, then invert it to select the original memory bytes.
    J.Move(jw32, JT1, JT0);
    J.Alu(jaAnd, jw32, JT0, JImm(not LastByte));
    J.Alu(jaAdd, jw64, JT2, JT0);
    J.Alu(jaAnd, jw32, JT1, JImm(LastByte));
    if Direction = jsShr then
      J.Alu(jaXor, jw32, JT1, JImm(LastByte));
    J.Shift(jsShl, jw32, jrT1, 3);
    J.Move(W, JT3, JImm(-1));
    J.Move(W, JT0, G(I.T));
    J.ShiftVariable(Direction, W, jrT3);
    J.ShiftVariable(Direction, W, jrT0);
    J.Alu(jaXor, W, JT3, JImm(-1));
    J.Alu(jaAnd, W, JT3, JMem(jrT2, 0));
    J.Alu(jaOr, W, JT0, JT3);
    J.Move(W, JMem(jrT2, 0), JT0);
    J.Alu(jaAdd, jw32, JMem(jrT4, 0), JImm(1));
    SlowCall(Slow, Done);
  end;

  // A halfword load (LH, LHU): its two bytes, little-endian.
  procedure Load16(Sign: Boolean);
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.ReadMap, 1, $FFFFFFFF, Slow);
    J.Move(jw8, JT0, JMem(jrT2, 1));
    J.Shift(jsShl, jw32, jrT0, 8);
    J.Move(jw8, JT1, JMem(jrT2, 0));
    J.Alu(jaOr, jw32, JT0, JT1);
    if Sign then
    begin
      J.Shift(jsShl, jw64, jrT0, 48);
      J.Shift(jsSar, jw64, jrT0, 48);
    end;
    J.Move(jw64, G(I.T), JT0);
    SlowCall(Slow, Done);
  end;

  // FPR[R] (as the COP1 handlers number it).
  function F(R: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, O.FPR + R * SizeOf(Cardinal));
  end;

  // To Slow while VU0 runs a micro program (the COP2 handlers wait for it
  // first): Running is FCop2's flag; False: no such flag, the handler only.
  function Idle(Slow: TJitLabel): Boolean;
  begin
    var Running := FCop2.RunningFlag;
    Result := Running <> nil;
    if not Result then
      Exit;
    J.Move(jw64, JT1, JImm(Int64(NativeUInt(Running))));
    J.Move(jw8, JT0, JMem(jrT1, 0));
    J.BranchTest(jcNe, jw8, JT0, JT0, Slow);
  end;

  // VF[R]'s address in T1 (a register of VU0, the EE's coprocessor 2).
  procedure VFAddress(R: Integer);
  begin
    J.Move(jw64, JT1, JImm(Int64(NativeUInt(@FCop2.VF[R]))));
  end;

begin
  J := FJit;
  O := EEJitOff;
  var H := I.Handler;
  Result := True;
  if H = @TEECPU.OpNOP then

  else if H = @TEECPU.OpSLL then
    Shift32(jsShl)
  else if H = @TEECPU.OpSRL then
    Shift32(jsShr)
  else if H = @TEECPU.OpSRA then
    Shift32(jsSar)
  else if H = @TEECPU.OpDSLL then
    Shift64(jsShl)
  else if H = @TEECPU.OpDSRL then
    Shift64(jsShr)
  else if H = @TEECPU.OpDSRA then
    Shift64(jsSar)
  else if H = @TEECPU.OpADDU then
    Arith32(jaAdd)
  else if H = @TEECPU.OpSUBU then
    Arith32(jaSub)
  else if H = @TEECPU.OpDADDU then
    Logic64(jaAdd, G(I.T), I.D)
  else if H = @TEECPU.OpDSUBU then
    Logic64(jaSub, G(I.T), I.D)
  else if H = @TEECPU.OpAND then
    Logic64(jaAnd, G(I.T), I.D)
  else if H = @TEECPU.OpOR then
    Logic64(jaOr, G(I.T), I.D)
  else if H = @TEECPU.OpXOR then
    Logic64(jaXor, G(I.T), I.D)
  else if H = @TEECPU.OpNOR then
  begin
    J.Move(jw64, JT0, G(I.S));
    J.Alu(jaOr, jw64, JT0, G(I.T));
    J.Alu(jaXor, jw64, JT0, JImm(-1));
    J.Move(jw64, G(I.D), JT0);
  end
  else if H = @TEECPU.OpSLT then
    SetIf(jcLt, G(I.T), I.D)
  else if H = @TEECPU.OpSLTU then
    SetIf(jcBelow, G(I.T), I.D)
  else if H = @TEECPU.OpADDIU then
    AddImmediate(jw32)
  else if H = @TEECPU.OpDADDIU then
    AddImmediate(jw64)
  else if H = @TEECPU.OpANDI then
    Logic64(jaAnd, JImm(I.Imm), I.T)
  else if H = @TEECPU.OpORI then
    Logic64(jaOr, JImm(I.Imm), I.T)
  else if H = @TEECPU.OpXORI then
    Logic64(jaXor, JImm(I.Imm), I.T)
  else if H = @TEECPU.OpLUI then
    J.Move(jw64, G(I.T), Imm32)
  else if H = @TEECPU.OpSLTI then
    SetIf(jcLt, Imm32, I.T)
  else if H = @TEECPU.OpSLTIU then
    SetIf(jcBelow, Imm32, I.T)
  else if (H = @TEECPU.OpMFHI) or (H = @TEECPU.OpMFLO) then
  begin
    if H = @TEECPU.OpMFHI then
      J.Move(jw64, JT0, JMem(jrSelf, O.HI))
    else
      J.Move(jw64, JT0, JMem(jrSelf, O.LO));
    J.Move(jw64, G(I.D), JT0);
  end
  else if (H = @TEECPU.OpMTHI) or (H = @TEECPU.OpMTLO) then
  begin
    J.Move(jw64, JT0, G(I.S));
    if H = @TEECPU.OpMTHI then
      J.Move(jw64, JMem(jrSelf, O.HI), JT0)
    else
      J.Move(jw64, JMem(jrSelf, O.LO), JT0);
  end
  else if (H = @TEECPU.OpMOVZ) or (H = @TEECPU.OpMOVN) then
  begin
    var Keep := J.NewLabel;
    J.Move(jw64, JT0, G(I.T));
    if H = @TEECPU.OpMOVZ then
      J.BranchTest(jcNe, jw64, JT0, JT0, Keep)
    else
      J.BranchTest(jcEq, jw64, JT0, JT0, Keep);
    J.Move(jw64, JT0, G(I.S));
    J.Move(jw64, G(I.D), JT0);
    J.Bind(Keep);
  end
  else if H = @TEECPU.OpBEQ then
    BranchIf(jcEq, G(I.T))
  else if H = @TEECPU.OpBNE then
    BranchIf(jcNe, G(I.T))
  else if H = @TEECPU.OpBLEZ then
    BranchIf(jcLe, JImm(0))
  else if H = @TEECPU.OpBGTZ then
    BranchIf(jcGt, JImm(0))
  else if H = @TEECPU.OpBLTZ then
    BranchIf(jcLt, JImm(0))
  else if H = @TEECPU.OpBGEZ then
    BranchIf(jcGe, JImm(0))
  else if H = @TEECPU.OpBEQL then
    BranchLikely(jcEq, G(I.T))
  else if H = @TEECPU.OpBNEL then
    BranchLikely(jcNe, G(I.T))
  else if H = @TEECPU.OpBLEZL then
    BranchLikely(jcLe, JImm(0))
  else if H = @TEECPU.OpBGTZL then
    BranchLikely(jcGt, JImm(0))
  else if H = @TEECPU.OpBLTZL then
    BranchLikely(jcLt, JImm(0))
  else if H = @TEECPU.OpBGEZL then
    BranchLikely(jcGe, JImm(0))
  else if (H = @TEECPU.OpJ) or (H = @TEECPU.OpJAL) then
  begin
    J.Move(jw8, JMem(jrSelf, O.BranchTaken), JImm(1));
    J.Move(jw32, JMem(jrSelf, O.BranchTarget), Imm32);
    if H = @TEECPU.OpJAL then
      J.Move(jw64, G(31), JImm(Int64(Integer(I.Addr + 8))));
  end
  else if (H = @TEECPU.OpJR) or (H = @TEECPU.OpJALR) then
  begin
    J.Move(jw32, JT0, G(I.S));
    J.Move(jw32, JMem(jrSelf, O.BranchTarget), JT0);
    J.Move(jw8, JMem(jrSelf, O.BranchTaken), JImm(1));
    if H = @TEECPU.OpJALR then
      J.Move(jw64, G(I.D), JImm(Int64(Integer(I.Addr + 8))));
  end
  else if H = @TEECPU.OpLW then
    Load(jw32, True, 3)
  else if H = @TEECPU.OpLWU then
    Load(jw32, False, 3)
  else if H = @TEECPU.OpLD then
    Load(jw64, False, 7)
  else if H = @TEECPU.OpLB then
    Load(jw8, True, 0)
  else if H = @TEECPU.OpLBU then
    Load(jw8, False, 0)
  else if H = @TEECPU.OpSWL then
    MergeStore(jw32, 3, jsShr)
  else if H = @TEECPU.OpSWR then
    MergeStore(jw32, 3, jsShl)
  else if H = @TEECPU.OpSDL then
    MergeStore(jw64, 7, jsShr)
  else if H = @TEECPU.OpSDR then
    MergeStore(jw64, 7, jsShl)
  else if H = @TEECPU.OpSW then
    Store(jw32, 3)
  else if H = @TEECPU.OpSD then
    Store(jw64, 7)
  else if H = @TEECPU.OpSB then
    Store(jw8, 0)
  else if H = @TEECPU.OpLQ then
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.ReadMap, 0, not Cardinal(15), Slow);
    // A retained low half lives in a host integer register until spill.
    if J.HasVectors and (Registers[I.T] = jrSelf) then
    begin
      J.VectorLoad(jv0, JMem(jrT2, 0));
      J.VectorStore(G(I.T), jv0);
    end
    else
    begin
      J.Move(jw64, JT0, JMem(jrT2, 0));
      J.Move(jw64, G(I.T), JT0);
      J.Move(jw64, JT0, JMem(jrT2, 8));
      J.Move(jw64, GHi(I.T), JT0);
    end;
    SlowCall(Slow, Done);
  end
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  else if (H = @TEECPU.OpMMIKernel) and ((I.Op and $3F) in [$08, $28]) and (I.Sa in [18, 22, 26]) then
  begin
    // PEXTL / PEXTU interleave T then S. Both sources precede the
    // destination store, including when a register aliases the result.
    J.VectorLoad(jv0, G(I.T));
    J.VectorLoad(jv1, G(I.S));
    // Byte, halfword and word forms are four Sa slots apart.
    var Code := Byte($60 + (26 - I.Sa) div 4);
    if (I.Op and $20) <> 0 then
      Inc(Code, 8);
    J.EmitX64Bytes([$66, $0F, Code, $C1]); // punpck{l,h}{bw,wd,dq}
    J.VectorStore(G(I.D), jv0);
  end
  else if (H = @TEECPU.OpMMIKernel) and ((I.Op and $3F) = $08) and (I.Sa = 23) then
  begin
    // PPACH takes the low half of each word without saturating it.
    J.VectorLoad(jv0, G(I.T));
    J.VectorLoad(jv1, G(I.S));
    J.EmitX64Bytes([$66, $0F, $72, $F0, 16, $66, $0F, $72, $F1, 16]); // pslld
    J.EmitX64Bytes([$66, $0F, $72, $E0, 16, $66, $0F, $72, $E1, 16]); // psrad
    J.EmitX64Bytes([$66, $0F, $6B, $C1]); // packssdw
    J.VectorStore(G(I.D), jv0);
  end
  else if (H = @TEECPU.OpMMIKernel) and ((I.Op and $3F) in [$34, $36, $37, $3C, $3E, $3F]) then
  begin
    var Code := Byte($71 + ((I.Op shr 3) and 1));
    var Count := I.Sa;
    if Code = $71 then
      Count := Count and 15;
    var ModRM := Byte($F0);
    case I.Op and 3 of
      2:
        ModRM := $D0;
      3:
        ModRM := $E0;
    end;
    J.VectorLoad(jv0, G(I.T));
    J.EmitX64Bytes([$66, $0F, Code, ModRM, Count]); // psll / psrl / psra
    J.VectorStore(G(I.D), jv0);
  end
  else if FMMIKernels and (H = @TEECPU.OpMMI) and ((I.Op and $3F) = $09) and (I.Sa = 28) then
  begin
    // PMULTH: interleave low and signed high halves to recover all
    // eight products. LO takes 0,1,4,5; HI takes 2,3,6,7; D the evens.
    J.VectorLoad(jv0, G(I.S));
    J.VectorLoad(jv1, G(I.T));
    J.VectorShuffle(jv2, jv0, $E4);
    J.EmitX64Bytes([$66, $0F, $D5, $C1]); // pmullw xmm0, xmm1
    J.EmitX64Bytes([$66, $0F, $E5, $D1]); // pmulhw xmm2, xmm1
    J.VectorShuffle(jv3, jv0, $E4);
    J.EmitX64Bytes([$66, $0F, $61, $C2]); // punpcklwd xmm0, xmm2
    J.EmitX64Bytes([$66, $0F, $69, $DA]); // punpckhwd xmm3, xmm2
    J.VectorShuffle(jv1, jv0, $E4);
    J.VectorShuffle(jv2, jv0, $E4);
    J.VectorShufflePair(jv1, jv3, $44);
    J.VectorShufflePair(jv2, jv3, $EE);
    J.VectorShufflePair(jv0, jv3, $88);
    J.VectorStore(JMem(jrSelf, O.LO), jv1);
    J.VectorStore(JMem(jrSelf, O.HI), jv2);
    J.VectorStore(G(I.D), jv0);
  end
  else if FMMIKernels and (H = @TEECPU.OpMMI) and ((I.Op and $3F) = $30) and (I.Sa = 4) then
  begin
    // PMFHL.SH takes signed saturated halves in the original groups.
    J.VectorLoad(jv0, JMem(jrSelf, O.LO));
    J.VectorLoad(jv1, JMem(jrSelf, O.HI));
    J.EmitX64Bytes([$66, $0F, $6B, $C1]); // packssdw
    J.VectorShuffle(jv0, jv0, $D8);
    J.VectorStore(G(I.D), jv0);
  end
{$ENDIF}
  else if H = @TEECPU.OpMMIKernel then
  begin
    // The 64-bit ones written out (both sources read before the result is
    // written: it may be either), the others a direct call of the kernel.
    var Funct := I.Op and $3F;
    if (Funct = $09) and (I.Sa = 14) then // PCPYLD
    begin
      J.Move(jw64, JT0, G(I.S));
      J.Move(jw64, JT1, G(I.T));
      J.Move(jw64, G(I.D), JT1);
      J.Move(jw64, GHi(I.D), JT0);
    end
    else if (Funct = $29) and (I.Sa = 14) then // PCPYUD
    begin
      J.Move(jw64, JT0, GHi(I.S));
      J.Move(jw64, JT1, GHi(I.T));
      J.Move(jw64, G(I.D), JT0);
      J.Move(jw64, GHi(I.D), JT1);
    end
    else if ((Funct = $09) or (Funct = $29)) and (I.Sa in [18, 19]) then // PAND PXOR POR PNOR
    begin
      var Op := jaAnd;
      if Funct = $29 then
        Op := jaOr
      else if I.Sa = 19 then
        Op := jaXor;
      for var Half := 0 to 1 do
      begin
        J.Move(jw64, JT0, JMem(jrSelf, O.GPR + I.S * SizeOf(TPS2Reg128) + Half * 8));
        J.Alu(Op, jw64, JT0, JMem(jrSelf, O.GPR + I.T * SizeOf(TPS2Reg128) + Half * 8));
        if (Funct = $29) and (I.Sa = 19) then
          J.Alu(jaXor, jw64, JT0, JImm(-1));
        J.Move(jw64, JMem(jrSelf, O.GPR + I.D * SizeOf(TPS2Reg128) + Half * 8), JT0);
      end;
    end
    else
      J.Call(@EEMMIKernels[I.Imm].Kernel, [JAddr(jrSelf, O.GPR + I.S * SizeOf(TPS2Reg128)),
          JAddr(jrSelf, O.GPR + I.T * SizeOf(TPS2Reg128)), JAddr(jrSelf, O.GPR + I.D * SizeOf(TPS2Reg128)), JImm(I.Sa)]);
  end
  else if (H = @TEECPU.OpMMI) and ((I.Op and $3F) in [$10..$13]) then
  begin
    // MFHI1 MTHI1 MFLO1 MTLO1: the upper pipeline's HI/LO.
    case I.Op and $3F of
      $10:
        begin
          J.Move(jw64, JT0, JMem(jrSelf, O.HI + 8));
          J.Move(jw64, G(I.D), JT0);
        end;
      $11:
        begin
          J.Move(jw64, JT0, G(I.S));
          J.Move(jw64, JMem(jrSelf, O.HI + 8), JT0);
        end;
      $12:
        begin
          J.Move(jw64, JT0, JMem(jrSelf, O.LO + 8));
          J.Move(jw64, G(I.D), JT0);
        end;
    else
      begin
        J.Move(jw64, JT0, G(I.S));
        J.Move(jw64, JMem(jrSelf, O.LO + 8), JT0);
      end;
    end;
  end
  else if H = @TEECPU.OpLH then
    Load16(True)
  else if H = @TEECPU.OpLHU then
    Load16(False)
  else if H = @TEECPU.OpSH then
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.WriteMap, 1, $FFFFFFFF, Slow);
    J.Move(jw32, JT3, G(I.T));
    J.Move(jw8, JMem(jrT2, 0), JT3);
    J.Shift(jsShr, jw32, jrT3, 8);
    J.Move(jw8, JMem(jrT2, 1), JT3);
    Generation;
    SlowCall(Slow, Done);
  end
  else if H = @TEECPU.OpSLLV then
    Shift32(jsShl, True)
  else if H = @TEECPU.OpSRLV then
    Shift32(jsShr, True)
  else if H = @TEECPU.OpSRAV then
    Shift32(jsSar, True)
  else if H = @TEECPU.OpDSLLV then
    Shift64(jsShl, True)
  else if H = @TEECPU.OpDSRLV then
    Shift64(jsShr, True)
  else if H = @TEECPU.OpDSRAV then
    Shift64(jsSar, True)
  else if (H = @TEECPU.OpADD) or (H = @TEECPU.OpSUB) or (H = @TEECPU.OpADDI) then
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    var Dest := I.D;
    J.Move(jw32, JT0, G(I.S));
    if H = @TEECPU.OpADDI then
    begin
      Dest := I.T;
      J.CheckedAddSub32(jaAdd, Imm32, Slow);
    end
    else if H = @TEECPU.OpSUB then
      J.CheckedAddSub32(jaSub, G(I.T), Slow)
    else
      J.CheckedAddSub32(jaAdd, G(I.T), Slow);
    J.Move(jw64, G(Dest), JT0);
    SlowCall(Slow, Done);
  end
  else if H = @TEECPU.OpLWC1 then
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.ReadMap, 3, $FFFFFFFF, Slow, True);
    J.LoadIndexed(jw32, jrT0, jrT2, jrT0, False);
    J.Move(jw32, F((I.Op shr 16) and 31), JT0);
    SlowCall(Slow, Done);
  end
  else if H = @TEECPU.OpSWC1 then
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.WriteMap, 3, $FFFFFFFF, Slow);
    J.Move(jw32, JT3, F((I.Op shr 16) and 31));
    J.Move(jw32, JMem(jrT2, 0), JT3);
    Generation;
    SlowCall(Slow, Done);
  end
  else if H = @TEECPU.OpBC1 then
  begin
    J.Move(jw32, JT0, JMem(jrSelf, O.FCR31));
    J.Shift(jsShr, jw32, jrT0, 23);
    J.Alu(jaAnd, jw32, JT0, JImm(1));
    if (I.Op and $10000) = 0 then
      J.Alu(jaXor, jw32, JT0, JImm(1));
    if (I.Op and $20000) <> 0 then
    begin
      var Taken := J.NewLabel;
      J.BranchTest(jcNe, jw32, JT0, JT0, Taken);
      J.Move(jw8, JMem(jrSelf, O.Stop), JImm(StopSkip));
      Stop := J.NewLabel;
      J.Jump(Stop);
      J.Bind(Taken);
    end;
    J.Move(jw8, JMem(jrSelf, O.BranchTaken), JT0);
    J.Move(jw32, JMem(jrSelf, O.BranchTarget), Imm32);
  end
  else if H = @TEECPU.OpCFC1 then
  begin
    if I.S >= 16 then
      J.Move(jw32, JT0, JMem(jrSelf, O.FCR31))
    else
      J.Move(jw32, JT0, JImm($2E30));
    Put32(I.T);
  end
  else if H = @TEECPU.OpCTC1 then
  begin
    if I.S >= 16 then
    begin
      J.Move(jw32, JT0, G(I.T));
      J.Alu(jaAnd, jw32, JT0, JImm($0083C078));
      J.Alu(jaOr, jw32, JT0, JImm($01000001));
      J.Move(jw32, JMem(jrSelf, O.FCR31), JT0);
    end;
  end
  else if H = @TEECPU.OpFMOV then
  begin
    if I.S <> I.D then
    begin
      J.Move(jw32, JT0, F(I.S));
      J.Move(jw32, F(I.D), JT0);
    end;
  end
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  else if (H = @TEECPU.OpFPU) and ((I.Op shr 21) = $234) and ((I.Op and 63) = $20) and PS2VectorAVX512 then
  begin
    J.Move(jw32, JT0, F(I.S));
    J.Call(@EEJitWordToSingle, [JT0]);
    J.Move(jw32, F(I.D), JT0);
  end
  else if (H = @TEECPU.OpFPU) and ((I.Op shr 21) = $230) and ((I.Op and 63) = $24) then
  begin
    J.Move(jw32, JT0, F(I.S));
    J.Call(@EEJitSingleToWord, [JT0]);
    J.Move(jw32, F(I.D), JT0);
  end
{$ENDIF}
  else if (H = @TEECPU.OpFPU) and (((I.Op shr 21) and 31) = $10) and ((I.Op and $3F) in [$05, $07, $30]) then
  begin
    case I.Op and $3F of
      $05, $07:
        begin
          J.Move(jw32, JT0, F(I.S));
          if (I.Op and $3F) = $05 then
            J.Alu(jaAnd, jw32, JT0, JImm($7FFFFFFF))
          else
            J.Alu(jaXor, jw32, JT0, JImm(Int64($80000000)));
          J.Move(jw32, F(I.D), JT0);
          J.Alu(jaAnd, jw32, JMem(jrSelf, O.FCR31), JImm(Integer(not Cardinal(FlagsOU))));
        end;
      $30:
        J.Alu(jaAnd, jw32, JMem(jrSelf, O.FCR31), JImm(Integer(not Cardinal(FCRCondition))));
    end;
  end
  else if (H = @TEECPU.OpFADD) or (H = @TEECPU.OpFMUL) or
    ((H = @TEECPU.OpFPU) and (((I.Op shr 21) and 31) = $10) and ((I.Op and $3F) = 1)) then
  begin
    J.Alu(jaAnd, jw32, JMem(jrSelf, O.FCR31), JImm(not Integer(FlagsOU)));
    J.Move(jw32, JT1, F(I.S));
    J.Move(jw32, JT2, F(I.T));
    if (I.Op and $3F) = 1 then
      J.Alu(jaXor, jw32, JT2, JImm(Int64($80000000)));
    if H = @TEECPU.OpFMUL then
      J.Call(@TEECPU.FMul, [JSelf, JT1, JT2])
    else
      J.Call(@TEECPU.FAdd, [JSelf, JT1, JT2]);
    J.Move(jw32, F(I.D), JT0);
  end
  else if H = @TEECPU.OpMFC1 then
  begin
    J.Move(jw32, JT0, F(I.S));
    Put32(I.T);
  end
  else if H = @TEECPU.OpMTC1 then
  begin
    J.Move(jw32, JT0, G(I.T));
    J.Move(jw32, F(I.S), JT0);
  end
  else if H = @TEECPU.OpLQC2 then
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    if not Idle(Slow) then
      Exit(False);
    Address(O.ReadMap, 0, not Cardinal(15), Slow);
    var Ft := Integer((I.Op shr 16) and 31);
    if Ft <> 0 then
    begin
      VFAddress(Ft);
      J.Move(jw64, JT0, JMem(jrT2, 0));
      J.Move(jw64, JMem(jrT1, 0), JT0);
      J.Move(jw64, JT0, JMem(jrT2, 8));
      J.Move(jw64, JMem(jrT1, 8), JT0);
    end;
    SlowCall(Slow, Done);
  end
  else if H = @TEECPU.OpSQC2 then
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    if not Idle(Slow) then
      Exit(False);
    Address(O.WriteMap, 0, not Cardinal(15), Slow);
    // (T1, the page index, for Generation: the register through T3.)
    J.Move(jw64, JT3, JImm(Int64(NativeUInt(@FCop2.VF[(I.Op shr 16) and 31]))));
    J.Move(jw64, JT0, JMem(jrT3, 0));
    J.Move(jw64, JMem(jrT2, 0), JT0);
    J.Move(jw64, JT0, JMem(jrT3, 8));
    J.Move(jw64, JMem(jrT2, 8), JT0);
    Generation;
    SlowCall(Slow, Done);
  end
  else if (H = @TEECPU.OpCOP2) and (((I.Op shr 21) and 31) in [1, 5]) then
  begin
    // QMFC2, QMTC2: the whole register.
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    if not Idle(Slow) then
      Exit(False);
    var Fs := Integer((I.Op shr 11) and 31);
    if ((I.Op shr 21) and 31) = 1 then
    begin
      VFAddress(Fs);
      J.Move(jw64, JT0, JMem(jrT1, 0));
      J.Move(jw64, G(I.T), JT0);
      J.Move(jw64, JT0, JMem(jrT1, 8));
      J.Move(jw64, GHi(I.T), JT0);
    end
    else if Fs <> 0 then
    begin
      VFAddress(Fs);
      J.Move(jw64, JT0, G(I.T));
      J.Move(jw64, JMem(jrT1, 0), JT0);
      J.Move(jw64, JT0, GHi(I.T));
      J.Move(jw64, JMem(jrT1, 8), JT0);
    end;
    SlowCall(Slow, Done);
  end
  else if H = @TEECPU.OpSQ then
  begin
    var Slow := J.NewLabel;
    var Done := J.NewLabel;
    Address(O.WriteMap, 0, not Cardinal(15), Slow);
    // A retained low half lives in a host integer register until spill.
    if J.HasVectors and (Registers[I.T] = jrSelf) then
    begin
      J.VectorLoad(jv0, G(I.T));
      J.VectorStore(JMem(jrT2, 0), jv0);
    end
    else
    begin
      J.Move(jw64, JT3, G(I.T));
      J.Move(jw64, JMem(jrT2, 0), JT3);
      J.Move(jw64, JT3, GHi(I.T));
      J.Move(jw64, JMem(jrT2, 8), JT3);
    end;
    Generation;
    SlowCall(Slow, Done);
  end
  else
    Result := False;
end;

// Diagnostics, apart from RunBlocks: no string temporaries there.
procedure TEECPU.LogWatch(PC: Cardinal);
begin
  if WatchLog.Count < 100000 then
    WatchLog.Add(Format('%d at block %.8x after %.8x: %.8x -> %.8x', [Now^, PC, PCHistory[(PCHistoryPos - 1) and 15],
          WatchLast, WatchPtr^]));
  WatchLast := WatchPtr^;
end;

procedure TEECPU.RunBlocks;
var
  Prev, B: PEEBlock;
  Next: Cardinal;
  Count: Integer;
  Gen: Cardinal;
begin
  // Kept apart from Run's exception frame so its variables stay in registers.
  // (Code made without the diagnostics' checks, or with them, is made again
  // when they are switched.)
  var Diagnostics := (WatchPtr <> nil) or (BlockProfile <> nil);
  if Diagnostics <> FJitDiagnostics then
  begin
    ClearBlocks;
    FJitDiagnostics := Diagnostics;
  end;
  FExitRequest := False;
  UpdateInterrupts;
  FExitRequest := False;
  ExitTaken := False;
  Prev := nil;
  Gen := FBlockGen;
  while (Now^ < Deadline^) or Assigned(FOnDeadline) and FOnDeadline() do
  begin
    if FIntPending then
      if FIntDelay then
        FIntDelay := False
      else
      begin
        // Diagnostics: interrupts taken per line.
        Inc(InterruptsTaken[Ord(FInt1) * 2 + Ord(FInt0)]);
        EnterException(EEExcInterrupt);
        Prev := nil;
      end;
    var PC := S.PC;
    if (WatchPtr <> nil) and (WatchPtr^ <> WatchLast) then
      LogWatch(PC);
    if BlockProfile <> nil then
    begin
      var N: Int64;
      if not BlockProfile.TryGetValue(PC, N) then
        N := 0;
      BlockProfile.AddOrSetValue(PC, N + 1);
    end;
    PCHistory[PCHistoryPos and 15] := PC;
    Inc(PCHistoryPos);
    B := nil;
    if Prev <> nil then
    begin
      if Gen <> FBlockGen then
        Prev := nil
      else
      begin
        B := Prev.Link[0];
        if (B = nil) or (B.PC <> PC) then
        begin
          B := Prev.Link[1];
          if (B <> nil) and (B.PC <> PC) then
            B := nil;
        end;
        if (B <> nil) and ((B.GenPtr^ <> B.Gen) or (B.GenPtr2^ <> B.Gen2)) and not BlockValid(B) then
        begin
          B.PC := 1;
          B := nil;
        end;
      end;
    end;
    if B = nil then
    begin
      Gen := FBlockGen;
      if ((PC and 3) <> 0) or (FReadMap[PC shr 12] = nil) then
      begin
        FetchFault(PC);
        Inc(Now^);
        Prev := nil;
        Continue;
      end;
      B := FindBlock(PC);
      if B = nil then
        B := BuildBlock(PC);
      if (Prev <> nil) and (B <> nil) and (Gen = FBlockGen) then
      begin
        Prev.Link[1] := Prev.Link[0];
        Prev.Link[0] := B;
      end;
      Gen := FBlockGen;
    end;
    if FUseJit then
    begin
      if (B.Native = nil) and (B.Heat < JitHeat) then
      begin
        Inc(B.Heat);
        if B.Heat = JitHeat then
          B.Native := JitCompile(B);
      end;
      if B.Native <> nil then
      begin
        FInJit := True;
        Count := FJit.Invoke(B.Native, NativeUInt(Self), 0, 0, 0);
        FInJit := False;
        Inc(FJitBlocks);
        Next := S.PC;
        // (Blocks chained to: the last ran Count instructions, the others
        // are counted.)
        B := FJitLast;
        if FJitResetPending then
        begin
          FJitResetPending := False;
          FJit.Reset;
          FJitChainDispatch := nil;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
          if FJitFloatPlans <> nil then
            FJitFloatPlans.Clear;
          if FJitMappedPlans <> nil then
            FJitMappedPlans.Clear;
{$ENDIF}
          Inc(FJitResets);
        end;
      end
      else
        Count := Execute(B.Insts, B.Count, Next);
    end
    else
      Count := Execute(B.Insts, B.Count, Next);
    S.PC := Next;
    Inc(InstructionsExecuted, Count);
    Inc(Now^, Count);
    // A polling block about to turn again: memory and registers stay as they
    // are until the next event (devices change them only then), so its turns
    // up to the deadline change nothing but time; they pass at once, as many
    // whole turns as would run.
    if B.Poll
      and (Next = B.PC)
      and not FIntPending
      and not FExitRequest
      and (Now^ < Deadline^)
      and (WatchPtr = nil)
      and (BlockProfile = nil)
      and PollQuiet(B) then
    begin
      var Turns := (Deadline^ - Now^ + B.Count - 1) div B.Count;
      Inc(Now^, Turns * B.Count);
      Inc(InstructionsExecuted, Turns * B.Count);
      Inc(PollCycles, Turns * B.Count);
      for var K := 1 to Min(Turns, Length(PCHistory)) do
      begin
        PCHistory[PCHistoryPos and 15] := B.PC;
        Inc(PCHistoryPos);
      end;
    end
    // The same for a turn of two blocks (the one before, then B): whole turns
    // that end before the deadline (the last, partial one runs as usual).
    else if (Prev <> nil)
      and (Next = Prev.PC)
      and not FIntPending
      and not FExitRequest
      and (WatchPtr = nil)
      and (BlockProfile = nil)
      and PollsWith(Prev, B)
      and PollQuiet(B) then
    begin
      var Turn := Prev.Count + B.Count;
      var Turns := (Deadline^ - Now^ - 1) div Turn;
      if Turns > 0 then
      begin
        Inc(Now^, Turns * Turn);
        Inc(InstructionsExecuted, Turns * Turn);
        Inc(PollCycles, Turns * Turn);
        for var K := 1 to Min(Turns, Length(PCHistory) div 2) do
        begin
          PCHistory[PCHistoryPos and 15] := Prev.PC;
          PCHistory[(PCHistoryPos + 1) and 15] := B.PC;
          Inc(PCHistoryPos, 2);
        end;
      end;
    end;
    // A loop that only counts down: its turns before the deadline (or before
    // its last one) pass at once, the counter as they would leave it.
    if (B.CountKind <> 0)
      and SkipCountdowns
      and (Next = B.PC)
      and not FIntPending
      and not FExitRequest
      and (Now^ < Deadline^)
      and (WatchPtr = nil)
      and (BlockProfile = nil) then
      SkipCountdown(B);
    // A spin that only waits: nothing changes until the next event, so the
    // time up to the deadline passes at once.
    if B.Spin and SkipSpins and (Next = B.PC) and not FIntPending and not FExitRequest and (Now^ < Deadline^) then
    begin
      // (Whole turns, as many as would start before the deadline: where the
      // time ends up does not depend on deadlines met on the way.)
      var Turns := (Deadline^ - Now^ + B.Count - 1) div B.Count;
      Inc(SpinCycles, Turns * B.Count);
      Inc(Now^, Turns * B.Count);
    end;
    Prev := B;
    if FJitFull then
    begin
      // (The code writer is full: blocks and code start over.)
      FJitFull := False;
      ClearBlocks;
      Gen := FBlockGen;
      Prev := nil;
    end;
    if FExitRequest then
    begin
      FExitRequest := False;
      if not FIntPending then
      begin
        ExitTaken := True;
        Break;
      end;
    end;
  end;
end;

// Whether a turn of a loop, the blocks in Blocks one after the other (each
// falling through to the next), only polls: the last ends with a non-likely
// conditional branch back to LoopPC, the others with none or a non-likely
// conditional branch (their delay slots run either way), and the other
// instructions are loads, register arithmetic and NOPs (no stores, traps,
// HI/LO, coprocessors) that read no register the turn writes unless the turn
// wrote it earlier. A turn then computes the same registers from the same
// memory and branches the same way. Its loads (Loads, Count) have addresses
// constant within the turn (LUI/ORI/ADDIU/XORI/ANDI from constants) or a
// register it never writes plus the offset.
function TEECPU.PollCode(const Blocks: array of PEEBlock; LoopPC: Cardinal; var Loads: array of TEEPollLoad; out LoadCount: Integer): Boolean;
var
  Known: array[0..32] of Boolean;
  Value: array[0..32] of Cardinal;
  Written, LiveIn, dynamic: set of 0..32;

  procedure Read(R: Integer);
  begin
    if (R <> 0) and not (R in Written) then
      Include(LiveIn, R);
  end;

  // False: a write to GPR 0 through a field not mapped to the dummy (32).
  function Write(R: Integer): Boolean;
  begin
    Result := R <> 0;
    if R = 32 then
      Exit;
    Include(Written, R);
    Known[R] := False;
  end;

  function Conditional(H: Pointer): Boolean;
  begin
    Result := (H = @TEECPU.OpBEQ) or (H = @TEECPU.OpBNE) or (H = @TEECPU.OpBLEZ) or (H = @TEECPU.OpBGTZ) or
      (H = @TEECPU.OpBLTZ) or (H = @TEECPU.OpBGEZ);
  end;

begin
  Result := False;
  LoadCount := 0;
  Written := [];
  LiveIn := [];
  dynamic := [];
  FillChar(Known, SizeOf(Known), 0);
  Known[0] := True;
  Value[0] := 0;
  for var N := 0 to High(Blocks) do
  begin
    var B := Blocks[N];
    // Where its branch is (-1: none, it runs on past its end).
    var BranchAt := -1;
    if (B.Count >= 2) and ((B.Insts[B.Count - 1].Flags and IFSlot) <> 0) then
      BranchAt := B.Count - 2;
    if N = High(Blocks) then
    begin
      if (BranchAt < 0) or not Conditional(B.Insts[BranchAt].Handler) or (B.Insts[BranchAt].Imm <> LoopPC) then
        Exit;
    end
    else if BranchAt >= 0 then
    begin
      if not Conditional(B.Insts[BranchAt].Handler) then
        Exit;
    end
    else if (B.Count > 0) and ((B.Insts[B.Count - 1].Flags and IFEnd) <> 0) then
      Exit;
    for var K := 0 to B.Count - 1 do
    begin
      var I := B.Insts + K;
      var H := I.Handler;
      if K = BranchAt then
      begin
        Read(I.S);
        if (H = @TEECPU.OpBEQ) or (H = @TEECPU.OpBNE) then
          Read(I.T);
      end
      else if H = @TEECPU.OpNOP then

      else if H = @TEECPU.OpLUI then
      begin
        if not Write(I.T) then
          Exit;
        Known[I.T] := True;
        Value[I.T] := I.Imm;
      end
      else if (H = @TEECPU.OpORI) or (H = @TEECPU.OpXORI) or (H = @TEECPU.OpANDI) or (H = @TEECPU.OpADDIU) then
      begin
        Read(I.S);
        var Was := Known[I.S];
        var V := Value[I.S];
        if not Write(I.T) then
          Exit;
        if Was then
        begin
          if H = @TEECPU.OpORI then
            V := V or I.Imm
          else if H = @TEECPU.OpXORI then
            V := V xor I.Imm
          else if H = @TEECPU.OpANDI then
            V := V and I.Imm
          else
            V := Add32(V, I.Imm);
          Known[I.T] := True;
          Value[I.T] := V;
        end;
      end
      else if (H = @TEECPU.OpSLTI) or (H = @TEECPU.OpSLTIU) or (H = @TEECPU.OpDADDIU) then
      begin
        Read(I.S);
        if not Write(I.T) then
          Exit;
      end
      else if (H = @TEECPU.OpADDU) or (H = @TEECPU.OpSUBU) or (H = @TEECPU.OpAND) or (H = @TEECPU.OpOR) or
        (H = @TEECPU.OpXOR) or (H = @TEECPU.OpNOR) or (H = @TEECPU.OpSLT) or (H = @TEECPU.OpSLTU) or
        (H = @TEECPU.OpDADDU) or (H = @TEECPU.OpDSUBU) then
      begin
        Read(I.S);
        Read(I.T);
        Write(I.D);
      end
      else if (H = @TEECPU.OpSLL) or (H = @TEECPU.OpSRL) or (H = @TEECPU.OpSRA) or (H = @TEECPU.OpDSLL) or
        (H = @TEECPU.OpDSRL) or (H = @TEECPU.OpDSRA) then
      begin
        Read(I.T);
        Write(I.D);
      end
      else if (H = @TEECPU.OpLB) or (H = @TEECPU.OpLBU) or (H = @TEECPU.OpLH) or (H = @TEECPU.OpLHU) or
        (H = @TEECPU.OpLW) or (H = @TEECPU.OpLWU) or (H = @TEECPU.OpLD) then
      begin
        if LoadCount > High(Loads) then
          Exit;
        Read(I.S);
        if Known[I.S] then
        begin
          Loads[LoadCount].Base := -1;
          Loads[LoadCount].Address := Add32(Value[I.S], I.Imm);
        end
        else
        begin
          Loads[LoadCount].Base := I.S;
          Loads[LoadCount].Address := I.Imm;
          Include(dynamic, I.S);
        end;
        Inc(LoadCount);
        if not Write(I.T) then
          Exit;
      end
      else
        Exit;
    end;
  end;
  Result := (LiveIn * Written = []) and (dynamic * Written = []);
end;

// A block that polls by itself (PollCode, a turn of one block).
procedure TEECPU.FindPoll(B: PEEBlock);
begin
  B.PollFirst := nil;
  B.PollPair := False;
  B.Poll := PollCode([B], B.PC, B.PollLoads, B.PollLoadCount);
end;

procedure TEECPU.FindPrefixScan(B: PEEBlock);

  function Major(K: Integer): Cardinal;
  begin
    Result := B.Code[K] shr 26;
  end;

  function RS(K: Integer): Byte;
  begin
    Result := Byte((B.Code[K] shr 21) and 31);
  end;

  function RT(K: Integer): Byte;
  begin
    Result := Byte((B.Code[K] shr 16) and 31);
  end;

  function Imm(K: Integer): Word;
  begin
    Result := Word(B.Code[K]);
  end;

  function Addiu(K: Integer; Reg: Byte; Delta: Word): Boolean;
  begin
    Result := (Major(K) = $09) and (RS(K) = Reg) and (RT(K) = Reg) and (Imm(K) = Delta);
  end;

  function Addu(K: Integer; Dest, A, C: Byte): Boolean;
  begin
    Result := (Major(K) = 0) and ((B.Code[K] and $7FF) = $21) and
      (((B.Code[K] shr 11) and 31) = Dest) and
      (((RS(K) = A) and (RT(K) = C)) or ((RS(K) = C) and (RT(K) = A)));
  end;

  function Distinct(const Registers: array of Byte): Boolean;
  begin
    var Used := Cardinal(1); // r0 is never a live scan register.
    for var R in Registers do
    begin
      var Bit := Cardinal(1) shl R;
      if (Used and Bit) <> 0 then
        Exit(False);
      Used := Used or Bit;
    end;
    Result := True;
  end;

begin
  B.ScanKind := 0;
  if (B.Count = 9) and (Major(0) = $23) and (Imm(0) = 0) and
    (Major(2) = $23) and (Imm(2) = 0) and (Major(4) = $0A) and
    (Major(6) = $2B) and (Major(7) = $05) and (Imm(7) = $FFF8) then
  begin
    var Src := RS(0);
    var Temp := RT(0);
    var Counter := RS(1);
    var Dest := RS(2);
    var Value := RT(2);
    var Pred := RT(4);
    if not Distinct([Src, Temp, Counter, Dest, Value, Pred]) or
      not Addiu(1, Counter, 1) or not Addiu(3, Src, 4) or (RS(4) <> Counter) or
      not Addu(5, Value, Temp, Value) or (RS(6) <> Dest) or (RT(6) <> Value) or (Imm(6) <> 4) or
      not (((RS(7) = Pred) and (RT(7) = 0)) or ((RS(7) = 0) and (RT(7) = Pred))) or
      not Addiu(8, Dest, 4) then
      Exit;
    B.ScanKind := 1;
    B.ScanSource := Src;
    B.ScanTemp := Temp;
    B.ScanCounter := Counter;
    B.ScanDest := Dest;
    B.ScanValue := Value;
    B.ScanPred := Pred;
    B.ScanBound := SmallInt(Imm(4));
  end
  else if (B.Count = 8) and (Major(0) = $25) and (Imm(0) = 0) and
    (Major(2) = $29) and (Major(5) = $0C) and (Imm(5) = $FFFF) and
    (Major(6) = 1) and (RT(6) = 1) and (Imm(6) = $FFF9) and (B.Code[7] = 0) then
  begin
    var Dest := RS(0);
    var Temp := RT(0);
    var Counter := RS(1);
    var Value := RT(2);
    if not Distinct([Dest, Temp, Counter, Value]) or not Addiu(1, Counter, $FFFF) or
      (RS(2) <> Dest) or (Imm(2) <> 0) or not Addu(3, Temp, Value, Temp) or
      not Addiu(4, Dest, 2) or (RS(5) <> Temp) or (RT(5) <> Value) or (RS(6) <> Counter) then
      Exit;
    B.ScanKind := 2;
    B.ScanTemp := Temp;
    B.ScanCounter := Counter;
    B.ScanDest := Dest;
    B.ScanValue := Value;
  end;
end;

// The first original turn has completed and taken the backward branch.
// All batched turns also take it. Keep the final turn and every unmapped,
// overlapping, code-writing or deadline tail on the original native path.
procedure TEECPU.JitPrefixScan(B: PEEBlock);
begin
  if (S.PC <> B.PC) or FIntPending or FExitRequest or FJitFull or FJitResetPending or
    (WatchPtr <> nil) or (BlockProfile <> nil) or (Now^ >= Deadline^) then
    Exit;
  var Allowed := (Deadline^ - Now^ - 1) div B.Count;
  var Counter := Int64(S.GPR[B.ScanCounter].Lo);
  if S.GPR[B.ScanCounter].Lo <> SX32(Cardinal(Counter)) then
    Exit;
  var Address := Cardinal(S.GPR[B.ScanDest].Lo);
  var Page := Address shr 12;
  var Target := FReadMap[Page];
  var Gen := FGenMap[Page];
  if (Target = nil) or (FWriteMap[Page] <> Target) or (Gen = nil) or (Gen = B.GenPtr) or (Gen = B.GenPtr2) then
    Exit;
  Inc(Target, Address and $FFF);
  var Count, Done: Integer;
  Done := 0;
  if B.ScanKind = 1 then
  begin
    var SrcAddress := Cardinal(S.GPR[B.ScanSource].Lo);
    var Src := FReadMap[SrcAddress shr 12];
    if (Src = nil) or (((SrcAddress or Address) and 3) <> 0) then
      Exit;
    var Turns := Min(Allowed, Int64(B.ScanBound) - Counter - 1);
    Turns := Min(Turns, Int64(($1000 - (SrcAddress and $FFF)) div 4));
    Turns := Min(Turns, Int64(($1000 - (Address and $FFF)) div 4) - 1);
    if Turns < 4 then
      Exit;
    Count := Integer(Turns);
    Inc(Src, SrcAddress and $FFF);
    // The source cannot observe any destination word written by the scan.
    if (NativeUInt(Src) < NativeUInt(Target) + NativeUInt((Count + 1) * 4)) and
      (NativeUInt(Target) + 4 < NativeUInt(Src) + NativeUInt(Count * 4)) then
      Exit;
    var Sum := PCardinal(Target)^;
    var Last: Cardinal := 0;
    while Done < Count do
    begin
      if FIntPending or FExitRequest then
        Break;
      Last := PCardinal(Src + Done * 4)^;
      Sum := Add32(Sum, Last);
      PCardinal(Target + (Done + 1) * 4)^ := Sum;
      Inc(Done);
    end;
    if Done = 0 then
      Exit;
    S.GPR[B.ScanTemp].Lo := SX32(Last);
    S.GPR[B.ScanValue].Lo := SX32(Sum);
    S.GPR[B.ScanSource].Lo := SX32(Add32(SrcAddress, Cardinal(Done * 4)));
    S.GPR[B.ScanDest].Lo := SX32(Add32(Address, Cardinal(Done * 4)));
    S.GPR[B.ScanCounter].Lo := SX32(Add32(Cardinal(Counter), Cardinal(Done)));
    S.GPR[B.ScanPred].Lo := 1;
  end
  else
  begin
    if ((Address and 1) <> 0) or (S.GPR[B.ScanValue].Lo > $FFFF) then
      Exit;
    var Turns := Min(Allowed, Counter);
    Turns := Min(Turns, Int64(($1000 - (Address and $FFF)) div 2));
    if Turns < 4 then
      Exit;
    Count := Integer(Turns);
    var Sum := Cardinal(S.GPR[B.ScanValue].Lo);
    var Last: Cardinal := 0;
    while Done < Count do
    begin
      if FIntPending or FExitRequest then
        Break;
      var Input := PWord(Target + Done * 2)^;
      PWord(Target + Done * 2)^ := Word(Sum);
      Last := Sum + Input;
      Sum := Last and $FFFF;
      Inc(Done);
    end;
    if Done = 0 then
      Exit;
    S.GPR[B.ScanTemp].Lo := SX32(Last);
    S.GPR[B.ScanValue].Lo := Sum;
    S.GPR[B.ScanDest].Lo := SX32(Add32(Address, Cardinal(Done * 2)));
    S.GPR[B.ScanCounter].Lo := SX32(Sub32(Cardinal(Counter), Cardinal(Done)));
  end;
  Gen^ := Add32(Gen^, Cardinal(Done));
  Inc(Now^, Int64(Done) * B.Count);
  Inc(InstructionsExecuted, Int64(Done) * B.Count);
  var History := PCHistoryPos and 15;
  for var K := 0 to Min(Done, Length(PCHistory)) - 1 do
    PCHistory[(History + K) and 15] := B.PC;
  PCHistoryPos := Integer(Add32(Cardinal(PCHistoryPos), Cardinal(Done)));
end;

// Whether B is a loop that only counts down to its exit (see TEEBlock's
// Count fields): back to its start by its non-likely BNE or BGTZ, its other
// instructions NOPs and the counter's; registers it compares with that it
// does not write.
procedure TEECPU.FindCountdown(B: PEEBlock);
var
  Others: array[0..3] of Integer;
begin
  B.CountKind := 0;
  if (B.Count < 2) or ((B.Insts[B.Count - 1].Flags and IFSlot) = 0) then
    Exit;
  var Br := B.Insts + (B.Count - 2);
  if (Br.Imm <> B.PC) or ((Br.Handler <> @TEECPU.OpBNE) and (Br.Handler <> @TEECPU.OpBGTZ)) then
    Exit;
  var OtherCount := 0;
  for var K := 0 to B.Count - 1 do
    if (K <> B.Count - 2) and (B.Insts[K].Handler <> @TEECPU.OpNOP) then
    begin
      if OtherCount > High(Others) then
        Exit;
      Others[OtherCount] := K;
      Inc(OtherCount);
    end;
  // The register the branch tests (and the one it compares with).
  var Tested, Cmp: Integer;
  if Br.Handler = @TEECPU.OpBGTZ then
  begin
    Tested := Br.S;
    Cmp := 255;
  end
  else
  begin
    Tested := Br.S;
    Cmp := Br.T;
  end;
  if OtherCount = 1 then
  begin
    var I := B.Insts + Others[0];
    if (Br.Handler = @TEECPU.OpBGTZ) and (I.S = Tested) and (I.T = Tested) and (Tested in [1..31])
      and ((I.Handler = @TEECPU.OpADDI) or ((I.Handler = @TEECPU.OpADDIU) and (I.Imm <> $FFFFFFFF)))
      and (Integer(I.Imm) < 0) then
    begin
      B.CountKind := 3;
      B.CountReg := Tested;
      B.CountStep := -Integer(I.Imm);
      B.CountCmp := 255;
      B.CountWide := False;
      B.CountAfter := Others[0] = B.Count - 1;
      Exit;
    end;
    if ((I.Handler <> @TEECPU.OpADDIU) and (I.Handler <> @TEECPU.OpDADDIU)) or (I.Imm <> $FFFFFFFF) or
      (I.S <> I.T) or (I.T = 0) or (I.T > 31) then
      Exit;
    var C := Integer(I.T);
    if (Cmp <> 255) and (Tested <> C) then
    begin
      // BNE x, counter.
      Cmp := Tested;
      Tested := Br.T;
    end;
    if (Tested <> C) or (Cmp = C) or ((Cmp <> 255) and (Cmp > 31)) then
      Exit;
    B.CountKind := 1;
    B.CountReg := C;
    B.CountCmp := Cmp;
    B.CountWide := I.Handler = @TEECPU.OpDADDIU;
    B.CountAfter := Others[0] = B.Count - 1;
    Exit;
  end;
  if OtherCount <> 4 then
    Exit;
  var L1 := B.Insts + Others[0];
  var Add := B.Insts + Others[1];
  var St := B.Insts + Others[2];
  var L2 := B.Insts + Others[3];
  if (L1.Handler <> @TEECPU.OpLW) or (Add.Handler <> @TEECPU.OpADDIU) or (St.Handler <> @TEECPU.OpSW) or
    (L2.Handler <> @TEECPU.OpLW) or (Others[3] > B.Count - 3) then
    Exit;
  var A := Integer(L1.T);
  var V := Integer(L2.T);
  var Base := Integer(L1.S);
  if (A = 0) or (A > 31) or (V = 0) or (V > 31) or (Add.S <> A) or (Add.T <> A) or (Add.Imm <> $FFFFFFFF) or
    (St.T <> A) or (St.S <> Base) or (L2.S <> Base) or (Base = A) or (Base = V) or (L1.Imm <> St.Imm) or
    (L1.Imm <> L2.Imm) then
    Exit;
  if (Cmp <> 255) and (Tested <> V) then
  begin
    Cmp := Tested;
    Tested := Br.T;
  end;
  if (Tested <> V) or ((Cmp <> 255) and ((Cmp > 31) or (Cmp = A) or (Cmp = V))) then
    Exit;
  B.CountKind := 2;
  B.CountReg := A;
  B.CountReg2 := V;
  B.CountBase := Base;
  B.CountOffset := L1.Imm;
  B.CountCmp := Cmp;
  B.CountWide := False;
  B.CountAfter := False;
end;

// B (FindCountdown) about to turn again, nothing due before the deadline:
// the turns that would start before it, but its last one, pass at once.
// Turn J leaves the counter C0 - J; the branch goes on while it (before the
// decrement where that is in the delay slot) is not the compared register
// (equal as 64 bits: never unless that is a 32-bit value sign-extended, for
// a 32-bit counter) or above zero.
procedure TEECPU.SkipCountdown(B: PEEBlock);
const
  Never = High(Int64);
begin
  var Allowed := 1 + (Deadline^ - Now^ - 1) div B.Count;
  var C0: Int64;
  var P: PByte := nil;
  var A: Cardinal := 0;
  if B.CountKind = 2 then
  begin
    A := Add32(Cardinal(S.GPR[B.CountBase].Lo), B.CountOffset);
    P := FReadMap[A shr 12];
    // (Not a word of the loop itself: its stores would change its code.)
    if (P = nil) or (FWriteMap[A shr 12] <> P) or ((A and 3) <> 0) or (Sub32(A, B.PC) < Cardinal(B.Count) * 4) then
      Exit;
    C0 := Integer(PCardinal(P + (A and $FFF))^);
  end
  else if B.CountWide then
    C0 := Int64(S.GPR[B.CountReg].Lo)
  else
  begin
    C0 := Integer(Cardinal(S.GPR[B.CountReg].Lo));
    if UInt64(C0) <> S.GPR[B.CountReg].Lo then
      Exit;
  end;
  // Turns up to and with the one that leaves the loop.
  var Turns: Int64;
  if B.CountKind = 3 then
  begin
    // The first iteration already executed. Subtracting a signed 16-bit
    // step from a positive word cannot overflow. Leave the exit iteration
    // to the CPU, including the decrement in a possible delay slot.
    if C0 <= 0 then
      Exit;
    Turns := (C0 - 1) div B.CountStep + 1 + Ord(B.CountAfter);
  end
  else if B.CountCmp = 255 then
  begin
    if B.CountAfter then
    begin
      if (C0 < 0) or (C0 = Never) then
        Exit;
      Turns := C0 + 1;
    end
    else
    begin
      if C0 < 1 then
        Exit;
      Turns := C0;
    end;
  end
  else
  begin
    var X := Int64(S.GPR[B.CountCmp].Lo);
    if not B.CountWide and (X <> Integer(Cardinal(X))) then
      Turns := Never
    else
    begin
      var D: UInt64;
      if B.CountWide then
        D := Sub64(UInt64(C0), UInt64(X))
      else
        D := Sub32(Cardinal(C0), Cardinal(X));
      if B.CountAfter then
        Turns := Int64(Min(D, UInt64(Never - 1))) + 1
      else if D = 0 then
      begin
        if B.CountWide then
          Turns := Never
        else
          Turns := Int64(1) shl 32;
      end
      else
        Turns := Int64(Min(D, UInt64(Never)));
    end;
  end;
  var K := Min(Turns - 1, Allowed);
  if K <= 0 then
    Exit;
  if B.CountKind = 3 then
  begin
    S.GPR[B.CountReg].Lo := UInt64(C0 - K * B.CountStep);
    // Only the last lap of the history ring needs stores.
    if K > Length(PCHistory) then
      PCHistoryPos := Integer(Add32(Cardinal(PCHistoryPos), Cardinal(K - Length(PCHistory))));
  end
  else if B.CountKind = 2 then
  begin
    var C := Sub32(Cardinal(C0), Cardinal(K));
    PCardinal(P + (A and $FFF))^ := C;
    FGenMap[A shr 12]^ := Add32(FGenMap[A shr 12]^, Cardinal(K));
    S.GPR[B.CountReg].Lo := SX32(C);
    S.GPR[B.CountReg2].Lo := SX32(C);
  end
  else if B.CountWide then
    S.GPR[B.CountReg].Lo := Sub64(UInt64(C0), UInt64(K))
  else
    S.GPR[B.CountReg].Lo := SX32(Sub32(Cardinal(C0), Cardinal(K)));
  Inc(Now^, K * B.Count);
  Inc(InstructionsExecuted, K * B.Count);
  Inc(CountdownCycles, K * B.Count);
  for var J := 1 to Min(K, Length(PCHistory)) do
  begin
    PCHistory[PCHistoryPos and 15] := B.PC;
    Inc(PCHistoryPos);
  end;
end;

// Whether First then Second (the next block where First runs on past its
// end) are a turn of a polling loop back to First (PollCode); learned in
// Second.
function TEECPU.PollsWith(First, Second: PEEBlock): Boolean;
begin
  if (First = nil) or (Second = nil) or Second.Poll then
    Exit(False);
  if Second.PollFirst <> First then
  begin
    Second.PollFirst := First;
    Second.PollPair := (Second.PC = First.PC + Cardinal(First.Count) * 4) and not First.Spin and
      PollCode([First, Second], First.PC, Second.PollLoads, Second.PollLoadCount);
  end;
  Result := Second.PollPair;
end;
// Whether B's loads read memory that only changes at events: RAM and the
// other directly mapped pages, or INTC_STAT and INTC_MASK (read without
// side effects).

function TEECPU.PollQuiet(B: PEEBlock): Boolean;
begin
  for var K := 0 to B.PollLoadCount - 1 do
  begin
    var A := B.PollLoads[K].Address;
    if B.PollLoads[K].Base >= 0 then
      A := Add32(Cardinal(S.GPR[B.PollLoads[K].Base].Lo), A);
    if FReadMap[A shr 12] <> nil then
      Continue;
    var E := FPhys[A shr 12];
    if (E and PhysValid) = 0 then
      Exit(False);
    var Phys := (E and $FFFFF000) or (A and $FFF);
    if (Phys and not $13) <> $1000F000 then
      Exit(False);
  end;
  Result := True;
end;

procedure TEECPU.SerializeState(State: TStateArchive);
begin
  State.Field(S, SizeOf(S));
  FCop2.SerializeState(State);
  State.Field(FScratch^, PS2ScratchpadSize);
  State.Field(FInt0, SizeOf(FInt0));
  State.Field(FInt1, SizeOf(FInt1));
  State.Field(FIntDelay, SizeOf(FIntDelay));
  if State.Loading then
  begin
    S.GPR[0] := Default(TPS2Reg128);
    RebuildMaps;
    UpdateInterrupts;
  end;
end;

initialization
  EEJitWorkOutOffsets;

end.

