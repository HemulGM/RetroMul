unit HW.SH4;

// Hitachi SH-4 (SH7750/SH7091) instruction interpreter: integer and FPU
// instructions, delay slots, exceptions and interrupt acceptance, store
// queues, operand-cache RAM and address translation through the UTLB (with
// translated 4 KiB pages cached until the TLB changes). Decoded blocks are
// cached per virtual PC and execution mode and validated against write
// generations of their 4 KiB code pages (and, translated, their mapping).
// References: Renesas SH-4 Software Manual (REJ09B0318) and SH7750 Series
// Hardware Manual (REJ09B0366). Define DC_CHECKED for range/overflow checks.
{$IFDEF DC_CHECKED}{$Q+}{$R+}{$ELSE}{$O+}{$Q-}{$R-}{$ENDIF}
{$EXCESSPRECISION OFF}
{$POINTERMATH ON}

interface

uses
  HW.HostFPU, System.SysUtils, System.Math, Core.Snapshots, HW.JIT;

const
  // TSH4TLBPage.Flags: device memory reached through the bus (reads,
  // writes), not accessible in user mode, valid in every address space.
  SH4PageDeviceRead = 1;
  SH4PageDeviceWrite = 2;
  SH4PagePrivileged = 4;
  SH4PageShared = 8;

  // Exception codes (EXPEVT) and vector offsets from VBR.
  SH4ExcTLBMissRead = $040;
  SH4ExcTLBMissWrite = $060;
  SH4ExcInitialWrite = $080;
  SH4ExcTLBProtRead = $0A0;
  SH4ExcTLBProtWrite = $0C0;
  SH4ExcAddressRead = $0E0;
  SH4ExcAddressWrite = $100;
  SH4ExcFPU = $120;
  SH4ExcTrap = $160;
  SH4ExcIllegal = $180;
  SH4ExcSlotIllegal = $1A0;
  SH4ExcFPUDisabled = $800;
  SH4ExcSlotFPUDisabled = $820;
  SH4SRWriteMask = $700083F3;
  SH4FPSCRMask = $003FFFFF;

type
  // Bus callbacks receive physical (29-bit) addresses outside the direct
  // pages. Size is 1, 2, 4 or 8 bytes; values are little-endian.
  TSH4BusRead = function(User: Pointer; Address: Cardinal; Size: Integer): UInt64;

  TSH4BusWrite = procedure(User: Pointer; Address: Cardinal; Value: UInt64; Size: Integer);
  // 32-byte store-queue or similar burst to a physical address.

  TSH4BusBurst = procedure(User: Pointer; Address: Cardinal; Data: PCardinal; Count: Integer);
  // On-chip modules outside the CPU core (P4 0xFF000000.., area 7).

  TSH4OnChipRead = function(User: Pointer; Address: Cardinal; Size: Integer): Cardinal;

  TSH4OnChipWrite = procedure(User: Pointer; Address, Value: Cardinal; Size: Integer);
  // Optional instruction fetch hook for test harnesses (all fetches when set).

  TSH4Fetch = function(User: Pointer; Address: Cardinal): Word;
  // Optional observer of instructions run by steps (diagnostics).

  TSH4StepHook = procedure(User: Pointer; PC: Cardinal);
  // Called for an illegal instruction; True when the owner handled it (HLE
  // firmware entry points) and set PC itself.

  TSH4IllegalHook = function(User: Pointer; Address: Cardinal): Boolean;

  // Physical 64 KiB pages: host memory or nil (callbacks). Gens points to
  // sixteen write-generation counters, one per 4 KiB of the page.
  TSH4PhysicalPages = array[0..8191] of PByte;

  TSH4PhysicalGens = array[0..8191] of PCardinal;

  PSH4PhysicalPages = ^TSH4PhysicalPages;

  PSH4PhysicalGens = ^TSH4PhysicalGens;

  TSH4StableRead = function(Physical: Cardinal): Boolean;

  TSH4Bus = record
    User: Pointer;
    Read: TSH4BusRead;
    Write: TSH4BusWrite;
    Burst: TSH4BusBurst;
    OnChipRead: TSH4OnChipRead;
    OnChipWrite: TSH4OnChipWrite;
    OnChipUser: Pointer;
    ReadPages, WritePages: PSH4PhysicalPages;
    Gens: PSH4PhysicalGens;
  end;

  TSH4FPBank = record
    case Integer of
      0:
        (S: array[0..15] of Single);
      1:
        (U: array[0..15] of Cardinal);
      2:
        (D: array[0..7] of Double);
      3:
        (Q: array[0..7] of UInt64);
  end;

  TSH4TLBEntry = record
    VPN, ASID, PPN, Flags, PTEA: Cardinal; // Flags: V SZ PR C D SH WT (PTEL bits)
  end;

  // Complete architectural state. FR/XF hold FRn at index n xor 1, so that
  // DRn (even n) is the native double D[n div 2]. R0..R7 always hold the
  // active bank; RBank the inactive one (swapped on SR.RB changes).
  TSH4Registers = array[0..15] of Cardinal;

  TSH4State = record
    R: TSH4Registers;
    RBank: array[0..7] of Cardinal;
    FR, XF: TSH4FPBank;
    PC, PR, GBR, VBR, SSR, SPC, SGR, DBR, MACH, MACL, FPUL, FPSCR: Cardinal;
    SR, T: Cardinal; // SR without T; T separately (0/1)
    // Delay slot across Step calls.
    DelaySlot: Boolean;
    DelayTarget: Cardinal;
    // RTE restores SR after its delay slot.
    RTEPending: Boolean;
    RTESR: Cardinal;
    Sleeping: Boolean;
    // CCN.
    PTEH, PTEL, PTEA, TTB, TEA, MMUCR, CCR, TRA, EXPEVT, INTEVT, QACR0, QACR1, BASRA, BASRB: Cardinal;
    SQ: array[0..1, 0..7] of Cardinal;
    UTLB: array[0..63] of TSH4TLBEntry;
    ITLB: array[0..3] of TSH4TLBEntry;
    OCRAM: array[0..8191] of Byte;
  end;

  TSH4Inst = record
    Kind: Byte;
    N, M: Byte;
    Flags: Byte;
    Imm: Cardinal;
    Addr: Cardinal;
  end;

  PSH4Inst = ^TSH4Inst;

  TSH4Search = record
    Tag, Generation, PhysicalBase: Cardinal;
    Entry: Integer;
  end;

  PSH4Block = ^TSH4Block;

  TSH4Block = record
    PC, Mode: Cardinal;
    Count: Integer;
    // Code reached through the UTLB (Translated): its physical address,
    // checked again when translations changed since Epoch. Phys and Epoch
    // fill alignment gaps.
    Phys: Cardinal;
    Insts: PSH4Inst;
    Code: PWord;
    Words: Integer;
    Epoch: Cardinal;
    GenPtr, GenPtr2: PCardinal;
    Gen, Gen2: Cardinal;
    Next: PSH4Block;
    // Recently followed successors (validated by PC, mode and code).
    Link: array[0..1] of PSH4Block;
    Idle, Translated: Boolean;
    NestedHits: Cardinal;
    // Recompiler: the block's generated code (nil: none) and its entries
    // from RunBlocks before it is made.
    Runs: Integer;
    Native: Pointer;
  end;

  // A run of generated code (TSH4.JitRun): the last block it ran, its next
  // PC where it ran to its end, the instructions done where it stopped.
  TSH4JitCtx = record
    Block: PSH4Block;
    Next: Cardinal;
    Done: Integer;
  end;

  PSH4JitCtx = ^TSH4JitCtx;

  // A 4 KiB page of P0/P3 with a cached translation: host memory for reads
  // and (when allowed) writes, the physical page and its write generation,
  // SH4Page* flags and the address space (PTEH.ASID) it was translated in.
  TSH4TLBPage = record
    Read, Write: PByte;
    Gen: PCardinal;
    Phys: Cardinal;
    Flags, ASID: Byte;
  end;

  PSH4TLBPage = ^TSH4TLBPage;

  // Host memory of the 4 KiB pages of P0, or their cached translations.
  TSH4FastPages = array[0..$7FFFF] of PByte;

  PSH4FastPages = ^TSH4FastPages;

  TSH4FastWrites = array[0..$7FFFF] of PSH4TLBPage;

  PSH4FastWrites = ^TSH4FastWrites;

  TSH4 = class
  private
    const
      BlockBuckets = 16384;
      BlockChunkSize = 1024;
      InstChunkSize = 16384;
      MaxBlockInsts = 128;
      {$IFDEF CPU64BITS}
      MaxBlocks = 65536;
      MaxInstChunks = 96;
      {$ELSE}
      MaxBlocks = 16384;
      MaxInstChunks = 24;
      {$ENDIF}
  private
    FBus: TSH4Bus;
    FAllowZeroSlot: Boolean;
    FFetch: TSH4Fetch;
    FFetchUser: Pointer;
    FStepHook: TSH4StepHook;
    FStepUser: Pointer;
    FIllegalHook: TSH4IllegalHook;
    FIllegalUser: Pointer;
    // Pending interrupt from INTC (0: none).
    FIRQLevel: Integer;
    FIRQCode: Cardinal;
    // Set by slow paths; the executing instruction stops without side effects.
    FFault: Boolean;
    // Set by MMIO writes that need the run loop to return to the scheduler.
    FExitRequest: Boolean;
    FHostRoundSaved: TRoundingMode;
    FHostMaskSaved: TArithmeticExceptionMask;
    // Blocks.
    FBlockChunks: TArray<TArray<TSH4Block>>;
    FInstChunks: TArray<TArray<TSH4Inst>>;
    FCodeChunks: TArray<TArray<Word>>;
    FBlockCount, FInstChunk, FInstUsed, FCodeChunk, FCodeUsed: Integer;
    FBlocksBuilt: Int64;
    // Instructions of fused operations beyond one each, since the run loop
    // last counted them.
    FFusedExtra: Integer;
    // Wait loops (see IdleCheck): the candidate loop head, iterations seen,
    // probe phase and its starting point, writes logged while probing and a
    // count of accesses that rule a loop out (device memory, exceptions).
    FIdleHead, FIdleRejected: Cardinal;
    // The loop last skipped: probed again at once when reached after an
    // event (until rejected).
    FIdleSkipped: Cardinal;
    FIdleHits, FIdlePhase: Integer;
    FIdleNow0, FIdleCycles: Int64;
    FIdleSide0, FIdleEpoch: Cardinal;
    FIdleCounter: Cardinal;
    // The counter's host memory and write generation (IdleIteration).
    FIdleCounterHost: PByte;
    FIdleCounterGen: PCardinal;
    FJournalOn, FJournalFull: Boolean;
    // Writes while probing: the address written, the host memory and write
    // generation behind it, its physical address (FFFFFFFFh when not one
    // the probe accepts) and the contents before the first write.
    FJournal: array[0..15] of record
      Address: Cardinal;
      Size: Integer;
      Old: UInt64;
      Host: PByte;
      Gen: PCardinal;
      Phys: Cardinal;
    end;
    FJournalCount: Integer;
    FIdleReadOnly: Boolean;
    FSideEffects: Cardinal;
    // Block execution state shared with the operation handlers.
    FJumped, FExcepted: Boolean;
    FJumpTarget: Cardinal;
    FStop: Byte;
    FBlocksEnabled: Boolean;
    FLenient: Boolean;
    FScratch: array[0..1] of TSH4Inst;
  public
    // Keep registers and byte flags in range of single ARM64 loads/stores
    // from Self. The large maps and probe snapshot follow the hot fields.
    S: TSH4State;
  private
    // Address translation (MMUCR.AT): translated 4 KiB pages of P0 and P3
    // in chunks of 16 MiB allocated when first used, the indexes filled
    // since the last flush, the UTLB entry Translate last matched and a
    // counter bumped whenever translations change.
    FTLBChunks: TArray<TArray<TSH4TLBPage>>;
    FTLBFilled: TArray<Integer>;
    FTLBFilledCount: Integer;
    FTLBOverflow: Boolean;
    FTLBEntry: Integer;
    FTLBEpoch: Cardinal;
    FMapStale: Boolean;
    // The UTLB as Address and Mask = Key per entry (invalid: Mask 0, Key 1),
    // updated with the array, for a quick search: valid entries of 1 and
    // 4 KiB pages are in the set (bit per entry) for bits 12..17 of their
    // address, larger pages in FUTLBLarge.
    FUTLBKey, FUTLBMask: array[0..63] of Cardinal;
    FUTLBSets: array[0..63] of UInt64;
    // Successful associative searches, keyed at the smallest UTLB
    // granularity. Permissions and the replacement counter are live.
    FSearchGeneration: Cardinal;
    FSQGeneration, FSQTag, FSQBase: Cardinal;
    FUTLBLarge: UInt64;
    // Readable and writable pages of P0 as TLBPage found them, per processor
    // mode (user, privileged) and only for the current address space, so
    // translated accesses take one look-up; FFastRead and FFastWrite are the
    // current mode's. The entries set since the last clear are listed
    // (Mode shl 31 or Writing shl 30 or page).
    FFastMaps: array[0..1] of TArray<PByte>;
    FFastWriteMaps: array[0..1] of TArray<PSH4TLBPage>;
    FFastRead: PSH4FastPages;
    FFastWrite: PSH4FastWrites;
    FFastFilled: TArray<Cardinal>;
    FFastFilledCount: Integer;
    FFastOverflow: Boolean;
    // Recompiler (see JitCompile): in use, unavailable here (no code
    // generator), the code generator, whether its shared code is written and
    // where, the context of a run, entries before a block's code is made and
    // the handlers the code calls (SH4Ops by Kind).
    FUseJit, FJitUnavailable, FJitShared, FFastArcadeJIT: Boolean;
    FJit: TJitAsm;
    FTransformBounds, FDotBounds: Pointer;
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
    FVectorJit: TJitAsm;
    {$ENDIF}
    FJitEnter, FJitReturn, FJitChain, FJitDirect: NativeInt;
    FJitCtx: TSH4JitCtx;
    FJitHot: Integer;
    FJitOps: array[Byte] of Pointer;
    FJitCompiled, FJitRuns: Int64;
    FTrigPairs: TArray<UInt64>;
    FJitExits: array[0..15] of Int64;
    // The block being written: the accesses its code makes itself that take
    // the handler where they cannot (out of line: where, back to, which).
    FJitSlowLabel, FJitSlowBack: array[0..MaxBlockInsts + 1] of TJitLabel;
    FJitSlowStep: array[0..MaxBlockInsts + 1] of Integer;
    FJitSlowCount: Integer;
    function JitEmitOwn(B: PSH4Block; K: Integer): Boolean;
    procedure SetFastArcadeJIT(Value: Boolean);
    procedure SetRecompiler(Value: Boolean);
    function JitReady(B: PSH4Block): Boolean;
    procedure JitCompile(B: PSH4Block);
    procedure JitEmitShared;
    procedure JitEmitBlock(B: PSH4Block);
    procedure JitDrop;
    function JitRun(var B: PSH4Block; out Next: Cardinal): Integer;
    function JitStopped(B: PSH4Block; Done: Integer; out Next: Cardinal): Integer;
    procedure JitRTE;
    procedure JitCopyLoop(B: PSH4Block);
    procedure JitScanTable(B, Jump, Tail: PSH4Block);
    procedure FastFill(Address: Cardinal; Host: PByte; Page: PSH4TLBPage);
    procedure FastSelect; inline;
    procedure FastClear;
    procedure UpdateUTLBKey(Index: Integer);
    procedure UpdateUTLBKeys;
    procedure AssociativeWrite(Value: Cardinal);
    function TLBIndex(Address: Cardinal): Integer; inline;
    procedure TLBFill(Address, Physical: Cardinal; Writing: Boolean);
    function TLBPage(Address: Cardinal): PSH4TLBPage; inline;
    procedure TLBFlush;
    procedure TLBInvalidate(const E: TSH4TLBEntry);
    // Sets FMapStale when the block's code moved (rather than not mapped now).
    function BlockMapped(B: PSH4Block): Boolean;
    procedure BuildMaps;
    procedure MapPage(Page: Integer);
    function PhysicalPage(virtual: Cardinal; Writing: Boolean): PByte;
    function SlowRead(Address: Cardinal; Size: Integer): UInt64;
    procedure SlowWrite(Address: Cardinal; Value: UInt64; Size: Integer);
    // Accesses that miss the direct maps while translation pages are cached:
    // translated RAM without the general slow path.
    function TranslatedRead(Address: Cardinal; Size: Integer): UInt64;
    procedure TranslatedWrite(Address: Cardinal; Value: UInt64; Size: Integer);
    // Writes that miss the direct maps: store queues here, the rest through
    // TranslatedWrite or SlowWrite.
    procedure WriteMiss(Address: Cardinal; Value: UInt64; Size: Integer);
    function ReadControl(Address: Cardinal; Size: Integer): Cardinal;
    procedure WriteControl(Address, Value: Cardinal; Size: Integer);
    function Translate(Address: Cardinal; Writing: Boolean; out Physical: Cardinal): Boolean;
    procedure StoreQueueFlush(Address: Cardinal);
    procedure SwapBanks; inline;
    procedure SwapFPBanks; inline;
    procedure SetSRValue(Value: Cardinal);
    procedure SetFPSCRValue(Value: Cardinal);
    procedure ApplyHostRounding;
    function GetSRValue: Cardinal; inline;
    function Mode: Cardinal; inline;
    procedure EnterException(Code, Offset, ReturnPC: Cardinal);
    procedure Fault(Code: Cardinal; const I: TSH4Inst; Slot: Boolean);
    function FetchWord(Address: Cardinal; out Op: Word): Boolean;
    function Decode(Op: Word; Address, AMode: Cardinal; Slot: Boolean; out I: TSH4Inst): Boolean;
    function Execute(Insts: PSH4Inst; Count: Integer; out Next: Cardinal): Integer;
    // Operation handlers (SH4Ops); True stops the block.
    function OpFPUCheckedSlow(I: PSH4Inst): Boolean;
    function OpFPUChecked(I: PSH4Inst): Boolean;
    {$IF Defined(CPUX64) or Defined(CPUARM64)}
    function FinishChecked(I: PSH4Inst; OldFPSCR: Cardinal; Value: Single; Inexact: Boolean): Boolean; inline;
    function OpFADDChecked(I: PSH4Inst): Boolean;
    function OpFSUBChecked(I: PSH4Inst): Boolean;
    function OpFMULChecked(I: PSH4Inst): Boolean;
    function OpFDIVChecked(I: PSH4Inst): Boolean;
    function OpFMACChecked(I: PSH4Inst): Boolean;
    function OpFCMPEQChecked(I: PSH4Inst): Boolean;
    function OpFCMPGTChecked(I: PSH4Inst): Boolean;
    function OpFSQRTChecked(I: PSH4Inst): Boolean;
    function OpFLOATChecked(I: PSH4Inst): Boolean;
    function OpFTRCChecked(I: PSH4Inst): Boolean;
    {$ENDIF}
    function OpNOP(I: PSH4Inst): Boolean;
    function OpMOV(I: PSH4Inst): Boolean;
    function OpMOVI(I: PSH4Inst): Boolean;
    function OpMOVWPC(I: PSH4Inst): Boolean;
    function OpMOVLPC(I: PSH4Inst): Boolean;
    function OpMOVA(I: PSH4Inst): Boolean;
    function OpMOVBS(I: PSH4Inst): Boolean;
    function OpMOVWS(I: PSH4Inst): Boolean;
    function OpMOVLS(I: PSH4Inst): Boolean;
    function OpMOVBL(I: PSH4Inst): Boolean;
    function OpMOVWL(I: PSH4Inst): Boolean;
    function OpMOVLL(I: PSH4Inst): Boolean;
    function OpMOVBM(I: PSH4Inst): Boolean;
    function OpMOVWM(I: PSH4Inst): Boolean;
    function OpMOVLM(I: PSH4Inst): Boolean;
    function OpMOVBP(I: PSH4Inst): Boolean;
    function OpMOVWP(I: PSH4Inst): Boolean;
    function OpMOVLP(I: PSH4Inst): Boolean;
    function OpMOVBS0(I: PSH4Inst): Boolean;
    function OpMOVWS0(I: PSH4Inst): Boolean;
    function OpMOVLS0(I: PSH4Inst): Boolean;
    function OpMOVBL0(I: PSH4Inst): Boolean;
    function OpMOVWL0(I: PSH4Inst): Boolean;
    function OpMOVLL0(I: PSH4Inst): Boolean;
    function OpMOVBS4(I: PSH4Inst): Boolean;
    function OpMOVWS4(I: PSH4Inst): Boolean;
    function OpMOVLS4(I: PSH4Inst): Boolean;
    function OpMOVBL4(I: PSH4Inst): Boolean;
    function OpMOVWL4(I: PSH4Inst): Boolean;
    function OpMOVLL4(I: PSH4Inst): Boolean;
    function OpMOVBSG(I: PSH4Inst): Boolean;
    function OpMOVWSG(I: PSH4Inst): Boolean;
    function OpMOVLSG(I: PSH4Inst): Boolean;
    function OpMOVBLG(I: PSH4Inst): Boolean;
    function OpMOVWLG(I: PSH4Inst): Boolean;
    function OpMOVLLG(I: PSH4Inst): Boolean;
    function OpMOVT(I: PSH4Inst): Boolean;
    function OpSWAPB(I: PSH4Inst): Boolean;
    function OpSWAPW(I: PSH4Inst): Boolean;
    function OpXTRCT(I: PSH4Inst): Boolean;
    function OpADD(I: PSH4Inst): Boolean;
    function OpADDI(I: PSH4Inst): Boolean;
    function OpADDC(I: PSH4Inst): Boolean;
    function OpADDV(I: PSH4Inst): Boolean;
    function OpCMPEQ(I: PSH4Inst): Boolean;
    function OpCMPEQI(I: PSH4Inst): Boolean;
    function OpCMPHS(I: PSH4Inst): Boolean;
    function OpCMPGE(I: PSH4Inst): Boolean;
    function OpCMPHI(I: PSH4Inst): Boolean;
    function OpCMPGT(I: PSH4Inst): Boolean;
    function OpCMPPZ(I: PSH4Inst): Boolean;
    function OpCMPPL(I: PSH4Inst): Boolean;
    function OpCMPSTR(I: PSH4Inst): Boolean;
    function OpDIV0S(I: PSH4Inst): Boolean;
    function OpDIV0U(I: PSH4Inst): Boolean;
    function OpDIV1(I: PSH4Inst): Boolean;
    function OpROTDIV(I: PSH4Inst): Boolean;
    function OpDMULS(I: PSH4Inst): Boolean;
    function OpDMULU(I: PSH4Inst): Boolean;
    function OpDT(I: PSH4Inst): Boolean;
    function OpEXTSB(I: PSH4Inst): Boolean;
    function OpEXTSW(I: PSH4Inst): Boolean;
    function OpEXTUB(I: PSH4Inst): Boolean;
    function OpEXTUW(I: PSH4Inst): Boolean;
    function OpMACL(I: PSH4Inst): Boolean;
    function OpMACW(I: PSH4Inst): Boolean;
    function OpMULL(I: PSH4Inst): Boolean;
    function OpMULSW(I: PSH4Inst): Boolean;
    function OpMULUW(I: PSH4Inst): Boolean;
    function OpNEG(I: PSH4Inst): Boolean;
    function OpNEGC(I: PSH4Inst): Boolean;
    function OpSUB(I: PSH4Inst): Boolean;
    function OpSUBC(I: PSH4Inst): Boolean;
    function OpSUBV(I: PSH4Inst): Boolean;
    function OpAND(I: PSH4Inst): Boolean;
    function OpANDI(I: PSH4Inst): Boolean;
    function OpANDB(I: PSH4Inst): Boolean;
    function OpNOT(I: PSH4Inst): Boolean;
    function OpOR(I: PSH4Inst): Boolean;
    function OpORI(I: PSH4Inst): Boolean;
    function OpTASB(I: PSH4Inst): Boolean;
    function OpTST(I: PSH4Inst): Boolean;
    function OpTSTI(I: PSH4Inst): Boolean;
    function OpXOR(I: PSH4Inst): Boolean;
    function OpXORI(I: PSH4Inst): Boolean;
    function OpROTL(I: PSH4Inst): Boolean;
    function OpROTR(I: PSH4Inst): Boolean;
    function OpROTCL(I: PSH4Inst): Boolean;
    function OpROTCR(I: PSH4Inst): Boolean;
    function OpSHAD(I: PSH4Inst): Boolean;
    function OpSHLD(I: PSH4Inst): Boolean;
    function OpSHAL(I: PSH4Inst): Boolean;
    function OpSHAR(I: PSH4Inst): Boolean;
    function OpSHLL2(I: PSH4Inst): Boolean;
    function OpSHLL8(I: PSH4Inst): Boolean;
    function OpSHLL16(I: PSH4Inst): Boolean;
    function OpSHLR(I: PSH4Inst): Boolean;
    function OpSHLR2(I: PSH4Inst): Boolean;
    function OpSHLR8(I: PSH4Inst): Boolean;
    function OpSHLR16(I: PSH4Inst): Boolean;
    function OpBF(I: PSH4Inst): Boolean;
    function OpBT(I: PSH4Inst): Boolean;
    function OpBFS(I: PSH4Inst): Boolean;
    function OpBTS(I: PSH4Inst): Boolean;
    function OpBRA(I: PSH4Inst): Boolean;
    function OpBSR(I: PSH4Inst): Boolean;
    function OpBRAF(I: PSH4Inst): Boolean;
    function OpBSRF(I: PSH4Inst): Boolean;
    function OpJMP(I: PSH4Inst): Boolean;
    function OpJSR(I: PSH4Inst): Boolean;
    function OpRTS(I: PSH4Inst): Boolean;
    function OpRTE(I: PSH4Inst): Boolean;
    function OpCLRMAC(I: PSH4Inst): Boolean;
    function OpCLRS(I: PSH4Inst): Boolean;
    function OpCLRT(I: PSH4Inst): Boolean;
    function OpSETS(I: PSH4Inst): Boolean;
    function OpSETT(I: PSH4Inst): Boolean;
    function OpLDTLB(I: PSH4Inst): Boolean;
    function OpMOVCAL(I: PSH4Inst): Boolean;
    function OpPREF(I: PSH4Inst): Boolean;
    function OpSLEEP(I: PSH4Inst): Boolean;
    function OpTRAPA(I: PSH4Inst): Boolean;
    function OpLDCSR(I: PSH4Inst): Boolean;
    function OpLDCGBR(I: PSH4Inst): Boolean;
    function OpLDCVBR(I: PSH4Inst): Boolean;
    function OpLDCSSR(I: PSH4Inst): Boolean;
    function OpLDCSPC(I: PSH4Inst): Boolean;
    function OpLDCDBR(I: PSH4Inst): Boolean;
    function OpLDCBANK(I: PSH4Inst): Boolean;
    function OpLDCMSR(I: PSH4Inst): Boolean;
    function OpLDSMACH(I: PSH4Inst): Boolean;
    function OpLDSMACL(I: PSH4Inst): Boolean;
    function OpLDSPR(I: PSH4Inst): Boolean;
    function OpSTCSR(I: PSH4Inst): Boolean;
    function OpSTCGBR(I: PSH4Inst): Boolean;
    function OpSTCVBR(I: PSH4Inst): Boolean;
    function OpSTCSSR(I: PSH4Inst): Boolean;
    function OpSTCSPC(I: PSH4Inst): Boolean;
    function OpSTCSGR(I: PSH4Inst): Boolean;
    function OpSTCDBR(I: PSH4Inst): Boolean;
    function OpSTCBANK(I: PSH4Inst): Boolean;
    function OpSTCMSR(I: PSH4Inst): Boolean;
    function OpSTSMACH(I: PSH4Inst): Boolean;
    function OpSTSMACL(I: PSH4Inst): Boolean;
    function OpSTSPR(I: PSH4Inst): Boolean;
    function OpLDSFPSCR(I: PSH4Inst): Boolean;
    function OpLDSFPUL(I: PSH4Inst): Boolean;
    function OpSTSFPSCR(I: PSH4Inst): Boolean;
    function OpSTSFPUL(I: PSH4Inst): Boolean;
    function OpFMOV(I: PSH4Inst): Boolean;
    function OpFMOVLD(I: PSH4Inst): Boolean;
    function OpFMOVLD0(I: PSH4Inst): Boolean;
    function OpFMOVLDP(I: PSH4Inst): Boolean;
    function OpFMOVST(I: PSH4Inst): Boolean;
    function OpFMOVST0(I: PSH4Inst): Boolean;
    function OpFMOVSTM(I: PSH4Inst): Boolean;
    function OpFMOVD(I: PSH4Inst): Boolean;
    function OpFMOVDLD(I: PSH4Inst): Boolean;
    function OpFMOVDST(I: PSH4Inst): Boolean;
    function OpFLDI0(I: PSH4Inst): Boolean;
    function OpFLDI1(I: PSH4Inst): Boolean;
    function OpFLDS(I: PSH4Inst): Boolean;
    function OpFSTS(I: PSH4Inst): Boolean;
    function OpFABS(I: PSH4Inst): Boolean;
    function OpFNEG(I: PSH4Inst): Boolean;
    function OpFADD(I: PSH4Inst): Boolean;
    function OpFSUB(I: PSH4Inst): Boolean;
    function OpFMUL(I: PSH4Inst): Boolean;
    function OpFDIV(I: PSH4Inst): Boolean;
    function OpFMAC(I: PSH4Inst): Boolean;
    function OpFSQRT(I: PSH4Inst): Boolean;
    function OpFSRRA(I: PSH4Inst): Boolean;
    function OpFCMPEQ(I: PSH4Inst): Boolean;
    function OpFCMPGT(I: PSH4Inst): Boolean;
    function OpFLOAT(I: PSH4Inst): Boolean;
    function OpFTRC(I: PSH4Inst): Boolean;
    function OpFIPR(I: PSH4Inst): Boolean;
    function OpFTRV(I: PSH4Inst): Boolean;
    function OpFSCA(I: PSH4Inst): Boolean;
    function OpFSCHG(I: PSH4Inst): Boolean;
    function OpFRCHG(I: PSH4Inst): Boolean;
    function OpDABS(I: PSH4Inst): Boolean;
    function OpDNEG(I: PSH4Inst): Boolean;
    function OpDADD(I: PSH4Inst): Boolean;
    function OpDSQRT(I: PSH4Inst): Boolean;
    function OpDCMPEQ(I: PSH4Inst): Boolean;
    function OpDCMPGT(I: PSH4Inst): Boolean;
    function OpDFLOAT(I: PSH4Inst): Boolean;
    function OpDFTRC(I: PSH4Inst): Boolean;
    function OpFCNVSD(I: PSH4Inst): Boolean;
    function OpFCNVDS(I: PSH4Inst): Boolean;
    function OpIllegal(I: PSH4Inst): Boolean;
    procedure Div1(N, M: Integer); inline;
    procedure RotateDivide(const I: TSH4Inst);
    procedure FuseBlock(Insts: PSH4Inst; var Count: Integer);
    procedure ClearBlocks;
    function FindBlock(PC, AMode: Cardinal): PSH4Block;
    function BuildBlock(PC, AMode: Cardinal): PSH4Block;
    function BlockValid(B: PSH4Block): Boolean;
    procedure RunBlocks;
    // Step in the host floating-point state Run sets up.
    procedure StepInstruction;
    procedure KeepIdleStart;
    procedure JournalWrite(A: Cardinal; Size: Integer);
    procedure JournalHost(A: Cardinal; Host: PByte; Gen: PCardinal; Phys: Cardinal; Size: Integer);
    function IdleIteration(out Counter: Cardinal; out Delta: Int64): Boolean;
    procedure IdleCheck;
    function Read8(A: Cardinal): Cardinal; inline;
    function Read16(A: Cardinal): Cardinal; inline;
    function Read32(A: Cardinal): Cardinal; inline;
    function Read64(A: Cardinal): UInt64; inline;
    procedure Write8(A, V: Cardinal); inline;
    procedure Write16(A, V: Cardinal); inline;
    procedure Write32(A, V: Cardinal); inline;
    procedure Write64(A: Cardinal; V: UInt64); inline;
  public
    // Advanced by executed instructions; the run loop stops at Deadline^.
    Now, Deadline: PInt64;
    InstructionsExecuted: Int64;
    // Wait loops run ahead to the next event (on by default; the result is
    // the same either way).
    IdleSkipping: Boolean;
    FastVectors: Boolean;
    // Optional bus contract: a side-effect-free aligned 32-bit read
    // whose value cannot change until the next scheduler event or write.
    StableRead: TSH4StableRead;
    // Diagnostics: clocks of wait-loop iterations accounted without running them.
    IdleCyclesSkipped: Int64;
    // Diagnostics (not serialized): exceptions taken and the first one.
    ExceptionCount: Int64;
    FirstExceptionPC, FirstExceptionCode, FirstExceptionPR: Cardinal;
    class var
      // Tests: entries from RunBlocks before a block's code is made (0: the
      // default) and HW.JIT's model in place of the code generator, for CPUs
      // created after they are set.
      JitHot: Integer;
      JitModel: Boolean;
      // Diagnostics: the chaining code counts where it stops (JitExits);
      // every instruction's handler called (none written out).
      JitStats, JitCallsOnly: Boolean;
    constructor Create(const Bus: TSH4Bus; NowCounter, DeadlineCounter: PInt64; AllowZeroSlot: Boolean = False);
    destructor Destroy; override;
    procedure Reset;
    // Physical page tables or MMU/OCRAM state changed.
    procedure RemapMemory;
    // One physical 64 KiB page's table entries changed.
    procedure RemapPhysical(Page: Integer);
    // Physical 64 KiB pages whose host memory the bus may withdraw and give
    // back while code runs (RemapPhysical): translated accesses to them
    // always go through the bus, so remapping them leaves cached
    // translations (and so the UTLB accesses that advance MMUCR.URC) alone.
    procedure SetVolatile(Page: Integer);
    procedure InvalidateBlocks;
    procedure SetFetchHook(Fetch: TSH4Fetch; User: Pointer);
    // Called with the PC of each instruction; code then runs by steps.
    procedure SetStepHook(Hook: TSH4StepHook; User: Pointer);
    procedure SetIllegalHook(Hook: TSH4IllegalHook; User: Pointer);
    // Highest pending INTC request: priority level 1..15 and INTEVT code.
    procedure SetInterrupt(Level: Integer; Code: Cardinal);
    procedure RequestExit; inline;
    // Executes until Now^ >= Deadline^ (whole blocks).
    procedure Run;
    // Executes exactly one instruction (a delay slot is a separate step).
    procedure Step;
    // Physical address from a virtual one with the current MMU state (the
    // low 29 bits where nothing maps it).
    function PhysicalAddress(virtual: Cardinal): Cardinal;
    // For high-level code standing in for the instruction at PC (system
    // calls): the physical address of a virtual one. Where the MMU cannot
    // translate it, the CPU takes the exception that instruction would and
    // the result is False; the handler returns to PC to run it again.
    function TranslateOrFault(Address: Cardinal; Writing: Boolean; out Physical: Cardinal): Boolean;
    // Accesses on behalf of the instruction at PC (1, 2 or 4 bytes); then
    // AccessFaulted is True when one failed and the CPU took its exception.
    function LoadVirtual(Address: Cardinal; Size: Integer): Cardinal;
    procedure StoreVirtual(Address, Value: Cardinal; Size: Integer);
    function AccessFaulted: Boolean;
    procedure SerializeState(Archive: TStateArchive);
    function SRValue: Cardinal;
    procedure SetSR(Value: Cardinal);
    procedure SetFPSCR(Value: Cardinal);
    property BlocksBuilt: Int64 read FBlocksBuilt;
    property BlocksEnabled: Boolean read FBlocksEnabled write FBlocksEnabled;
    // Blocks as generated code where HW.JIT has a code generator (else always
    // interpreted). Either way the same execution, bit for bit, so it may
    // change at any time; off by default.
    property FastArcadeJIT: Boolean read FFastArcadeJIT write SetFastArcadeJIT;
    property Recompiler: Boolean read FUseJit write SetRecompiler;
    // Diagnostics: blocks given code, runs of code from RunBlocks.
    property JitCompiled: Int64 read FJitCompiled;
    property JitRuns: Int64 read FJitRuns;
    function JitExits(Reason: Integer): Int64;
    // SingleStepTests conventions: no alignment, privilege or FPU-disable
    // exceptions. Never set for emulation.
    property Lenient: Boolean read FLenient write FLenient;
    property IRQLevel: Integer read FIRQLevel;
  private
    // Virtual 64 KiB pages for direct access (nil: slow path).
    FReadMap: array[0..65535] of PByte;
    FWriteMap: array[0..65535] of PByte;
    FGenMap: array[0..65535] of PCardinal;
    FZeroGens, FSinkGens: array[0..15] of Cardinal;
    FBlockHead: array[0..BlockBuckets - 1] of PSH4Block;
    FIdleStart: TSH4State;
    FSearch: array[0..255] of TSH4Search;
    // Physical 64 KiB pages marked by SetVolatile.
    FVolatile: array[0..8191] of Boolean;
  end;

implementation

uses
  HW.SH4.VectorFPU;

// Guest integer arithmetic wraps modulo 2^32 by definition; DC_CHECKED keeps
// range checks for host indexing.
{$Q-}

const
  SRT = $00000001;
  SRS = $00000002;
  SRQ = $00000100;
  SRM = $00000200;
  SRFD = $00008000;
  SRBL = $10000000;
  SRRB = $20000000;
  SRMD = $40000000;
  FPSCRDN = $00040000;
  FPSCRPR = $00080000;
  FPSCRSZ = $00100000;
  FPSCRFR = $00200000;
  ModeMD = 1;
  ModeFD = 2;
  ModePR = 4;
  ModeSZ = 8;

  // TSH4Inst.Flags
  IFEnd = 1;       // the block ends after this instruction
  IFDelayed = 2;   // delayed branch; the next instruction is its slot
  IFSlot = 4;      // executes in a delay slot

type
  TOp = (
    oIllegal, oSlotIllegal, oFPUDisabled, oSlotFPUDisabled,
    oNOP, oMOV, oMOVI, oMOVWPC, oMOVLPC, oMOVA,
    oMOVBS, oMOVWS, oMOVLS, oMOVBL, oMOVWL, oMOVLL,
    oMOVBM, oMOVWM, oMOVLM, oMOVBP, oMOVWP, oMOVLP,
    oMOVBS0, oMOVWS0, oMOVLS0, oMOVBL0, oMOVWL0, oMOVLL0,
    oMOVBS4, oMOVWS4, oMOVLS4, oMOVBL4, oMOVWL4, oMOVLL4,
    oMOVBSG, oMOVWSG, oMOVLSG, oMOVBLG, oMOVWLG, oMOVLLG,
    oMOVT, oSWAPB, oSWAPW, oXTRCT,
    oADD, oADDI, oADDC, oADDV, oCMPEQ, oCMPEQI, oCMPHS, oCMPGE, oCMPHI, oCMPGT, oCMPPZ, oCMPPL, oCMPSTR,
    oDIV0S, oDIV0U, oDIV1, oDMULS, oDMULU, oDT, oEXTSB, oEXTSW, oEXTUB, oEXTUW,
    oMACL, oMACW, oMULL, oMULSW, oMULUW, oNEG, oNEGC, oSUB, oSUBC, oSUBV,
    oAND, oANDI, oANDB, oNOT, oOR, oORI, oORB, oTASB, oTST, oTSTI, oTSTB, oXOR, oXORI, oXORB,
    oROTL, oROTR, oROTCL, oROTCR, oSHAD, oSHAL, oSHAR, oSHLD, oSHLL, oSHLL2, oSHLL8, oSHLL16,
    oSHLR, oSHLR2, oSHLR8, oSHLR16,
    oBF, oBFS, oBT, oBTS, oBRA, oBRAF, oBSR, oBSRF, oJMP, oJSR, oRTS, oRTE,
    oCLRMAC, oCLRS, oCLRT, oSETS, oSETT, oLDTLB, oMOVCAL, oOCB, oPREF, oSLEEP, oTRAPA,
    oLDCSR, oLDCGBR, oLDCVBR, oLDCSSR, oLDCSPC, oLDCDBR, oLDCBANK,
    oLDCMSR, oLDCMGBR, oLDCMVBR, oLDCMSSR, oLDCMSPC, oLDCMDBR, oLDCMBANK,
    oLDSMACH, oLDSMACL, oLDSPR, oLDSMMACH, oLDSMMACL, oLDSMPR,
    oSTCSR, oSTCGBR, oSTCVBR, oSTCSSR, oSTCSPC, oSTCSGR, oSTCDBR, oSTCBANK,
    oSTCMSR, oSTCMGBR, oSTCMVBR, oSTCMSSR, oSTCMSPC, oSTCMSGR, oSTCMDBR, oSTCMBANK,
    oSTSMACH, oSTSMACL, oSTSPR, oSTSMMACH, oSTSMMACL, oSTSMPR,
    oLDSFPSCR, oLDSFPUL, oLDSMFPSCR, oLDSMFPUL, oSTSFPSCR, oSTSFPUL, oSTSMFPSCR, oSTSMFPUL,
    oFMOV, oFMOVLD, oFMOVLD0, oFMOVLDP, oFMOVST, oFMOVST0, oFMOVSTM,
    oFMOVD, oFMOVDLD, oFMOVDLD0, oFMOVDLDP, oFMOVDST, oFMOVDST0, oFMOVDSTM,
    oFLDI0, oFLDI1, oFLDS, oFSTS, oFABS, oFNEG, oFADD, oFSUB, oFMUL, oFDIV, oFMAC, oFSQRT,
    oFCMPEQ, oFCMPGT, oFLOAT, oFTRC, oFSRRA, oFIPR, oFTRV, oFSCA, oFSCHG, oFRCHG,
    oDABS, oDNEG, oDADD, oDSUB, oDMUL, oDDIV, oDSQRT, oDCMPEQ, oDCMPGT, oDFLOAT, oDFTRC,
    oFCNVSD, oFCNVDS,
    // Fused runs of the division step pairs ROTCL Ra / DIV1 Rm,Rn (in either
    // order) that unrolled divisions consist of: N, M of DIV1, Imm = pairs
    // or Ra shl 16. They run exactly as the single instructions.
    oROTDIV, oDIVROT);

  // Operation handlers: methods of TSH4 called with Self; True stops the
  // block (FStop tells how).
  TSH4OpHandler = function(CPU: TSH4; I: PSH4Inst): Boolean;

const
  // A short polling loop may branch around a large body of work.
  // Limit the extended search to read-only loops. As for nearby
  // branches, two full iterations have to match before advancing.
  IdleNear = 256;
  IdleReach = 4096;
  StopNone = 0;
  StopLeave = 1; // the instruction completed and the block ends
  StopTrap = 2;  // TRAPA completed; the exception entry set PC

var
  SH4Ops: array[TOp] of TSH4OpHandler;
  SH4FPOps: array[TOp] of TSH4OpHandler;

{ Memory }

function TSH4.PhysicalPage(virtual: Cardinal; Writing: Boolean): PByte;
begin
  Result := nil;
  if virtual >= $E0000000 then
    Exit;
  if ((virtual < $80000000) or (virtual >= $C0000000)) and ((S.MMUCR and 1) <> 0) then
    Exit;
  var Physical := virtual and $1FFFFFFF;
  // Area 7 holds on-chip registers; 7C000000..7FFFFFFF the operand-cache RAM.
  if Physical >= $1C000000 then
    Exit;
  if Writing then
    Result := FBus.WritePages[Physical shr 16]
  else
    Result := FBus.ReadPages[Physical shr 16];
end;

procedure TSH4.MapPage(Page: Integer);
begin
  var virtual := Cardinal(Page) shl 16;
  FReadMap[Page] := PhysicalPage(virtual, False);
  FWriteMap[Page] := PhysicalPage(virtual, True);
  FGenMap[Page] := @FSinkGens[0];
  if FReadMap[Page] <> nil then
  begin
    var G := FBus.Gens[(virtual and $1FFFFFFF) shr 16];
    if G <> nil then
      FGenMap[Page] := G
    else if FWriteMap[Page] = nil then
      FGenMap[Page] := @FZeroGens[0];
  end;
end;

procedure TSH4.BuildMaps;
begin
  for var Page := 0 to 65535 do
    MapPage(Page);
end;

procedure TSH4.RemapMemory;
begin
  BuildMaps;
  if FTLBFilledCount > 0 then
    TLBFlush;
end;

procedure TSH4.RemapPhysical(Page: Integer);
begin
  // The eight virtual 64 KiB pages that alias a physical one.
  for var Top := 0 to 7 do
    MapPage((Top shl 13) or (Page and $1FFF));
  if (FTLBFilledCount > 0) and not FVolatile[Page and $1FFF] then
    TLBFlush;
end;

procedure TSH4.SetVolatile(Page: Integer);
begin
  FVolatile[Page and $1FFF] := True;
  if FTLBFilledCount > 0 then
    TLBFlush;
end;

function TSH4.Read8(A: Cardinal): Cardinal;
begin
  var P := FReadMap[A shr 16];
  if P <> nil then
    Result := (P + (A and $FFFF))^
  else if FTLBChunks <> nil then
    Result := Cardinal(TranslatedRead(A, 1))
  else
    Result := Cardinal(SlowRead(A, 1));
end;

function TSH4.Read16(A: Cardinal): Cardinal;
begin
  var P := FReadMap[A shr 16];
  if (P <> nil) and ((A and 1) = 0) then
    Result := PWord(P + (A and $FFFF))^
  else if FTLBChunks <> nil then
    Result := Cardinal(TranslatedRead(A, 2))
  else
    Result := Cardinal(SlowRead(A, 2));
end;

function TSH4.Read32(A: Cardinal): Cardinal;
begin
  var P := FReadMap[A shr 16];
  if (P <> nil) and ((A and 3) = 0) then
    Result := PCardinal(P + (A and $FFFF))^
  else if FTLBChunks <> nil then
    Result := Cardinal(TranslatedRead(A, 4))
  else
    Result := Cardinal(SlowRead(A, 4));
end;

function TSH4.Read64(A: Cardinal): UInt64;
begin
  var P := FReadMap[A shr 16];
  if (P <> nil) and ((A and 7) = 0) then
    Result := PUInt64(P + (A and $FFFF))^
  else if FTLBChunks <> nil then
    Result := TranslatedRead(A, 8)
  else
    Result := SlowRead(A, 8);
end;

procedure TSH4.Write8(A, V: Cardinal);
begin
  var P := FWriteMap[A shr 16];
  if P <> nil then
  begin
    if FJournalOn then
      JournalWrite(A, 1);
    (P + (A and $FFFF))^ := Byte(V);
    Inc(FGenMap[A shr 16][(A shr 12) and 15]);
  end
  else
    WriteMiss(A, V and $FF, 1);
end;

procedure TSH4.Write16(A, V: Cardinal);
begin
  var P := FWriteMap[A shr 16];
  if (P <> nil) and ((A and 1) = 0) then
  begin
    if FJournalOn then
      JournalWrite(A, 2);
    PWord(P + (A and $FFFF))^ := Word(V);
    Inc(FGenMap[A shr 16][(A shr 12) and 15]);
  end
  else
    WriteMiss(A, V and $FFFF, 2);
end;

procedure TSH4.Write32(A, V: Cardinal);
begin
  var P := FWriteMap[A shr 16];
  if (P <> nil) and ((A and 3) = 0) then
  begin
    if FJournalOn then
      JournalWrite(A, 4);
    PCardinal(P + (A and $FFFF))^ := V;
    Inc(FGenMap[A shr 16][(A shr 12) and 15]);
  end
  else
    WriteMiss(A, V, 4);
end;

procedure TSH4.Write64(A: Cardinal; V: UInt64);
begin
  var P := FWriteMap[A shr 16];
  if (P <> nil) and ((A and 7) = 0) then
  begin
    if FJournalOn then
      JournalWrite(A, 8);
    PUInt64(P + (A and $FFFF))^ := V;
    Inc(FGenMap[A shr 16][(A shr 12) and 15]);
  end
  else
    WriteMiss(A, V, 8);
end;

// The index of the lowest set bit of V (not 0): the bits below it, counted.
function LowestSetBit(V: UInt64): Integer; inline;
begin
  var X := (V and (not V + 1)) - 1;
  X := X - ((X shr 1) and $5555555555555555);
  X := (X and $3333333333333333) + ((X shr 2) and $3333333333333333);
  X := (X + (X shr 4)) and $0F0F0F0F0F0F0F0F;
  X := X + (X shr 8);
  X := X + (X shr 16);
  X := X + (X shr 32);
  Result := X and 127;
end;

function TSH4.Translate(Address: Cardinal; Writing: Boolean; out Physical: Cardinal): Boolean;
begin
  // UTLB search (ITLB shares it). Without AT, P0..P3 map to the low 29 bits.
  Result := True;
  FTLBEntry := -1;
  Physical := Address and $1FFFFFFF;
  if ((S.MMUCR and 1) = 0) or ((Address >= $80000000) and (Address < $C0000000)) then
    Exit;
  // URC, the entry LDTLB replaces, advances on every UTLB access and wraps
  // at URB (when set) or 64.
  var URC := ((S.MMUCR shr 10) and 63) + 1;
  var URB := (S.MMUCR shr 18) and 63;
  if (URC = 64) or ((URB > 0) and (URC = URB)) then
    URC := 0;
  S.MMUCR := (S.MMUCR and not Cardinal($FC00)) or (URC shl 10);
  var ASID := S.PTEH and $FF;
  var Shared := (S.MMUCR and $100) <> 0; // SV: single virtual memory
  var Tag := (Address and $FFFFFC00) or ASID;
  if Shared and ((S.SR and SRMD) <> 0) then
    Tag := Tag or $100;
  var Slot: ^TSH4Search;
  Slot := @FSearch[((Address shr 10) xor (Address shr 18)) and 255];
  var Found: Integer;
  if (Slot.Generation = FSearchGeneration) and (FSearchGeneration <> 0) and (Slot.Tag = Tag) then
  begin
    Found := Slot.Entry;
    Physical := Slot.PhysicalBase or (Address and $3FF);
  end
  else
  begin
    Found := -1;
    // Only the entries in the address's set and the large pages can match.
    var Candidates := FUTLBSets[(Address shr 12) and 63] or FUTLBLarge;
    while Candidates <> 0 do
    begin
      var I := LowestSetBit(Candidates);
      Candidates := Candidates and (Candidates - 1);
      if (Address and FUTLBMask[I]) <> FUTLBKey[I] then
        Continue;
      var E := S.UTLB[I];
      var Mask := FUTLBMask[I];
      if ((E.Flags and 2) = 0) and not (Shared and ((S.SR and SRMD) <> 0)) and (E.ASID <> ASID) then
        Continue;
      if Found >= 0 then
      begin
        // Multiple hit: treated as a miss (the hardware raises a reset).
        Found := -1;
        Break;
      end;
      Found := I;
      Physical := (E.PPN and Mask) or (Address and not Mask);
    end;
    if Found < 0 then
    begin
      S.TEA := Address;
      S.PTEH := (S.PTEH and $FF) or (Address and $FFFFFC00);
      FFault := True;
      if Writing then
        S.EXPEVT := SH4ExcTLBMissWrite
      else
        S.EXPEVT := SH4ExcTLBMissRead;
      Exit(False);
    end;
    Slot.Tag := Tag;
    Slot.Generation := FSearchGeneration;
    Slot.Entry := Found;
    Slot.PhysicalBase := Physical and $FFFFFC00;
  end;
  var E := S.UTLB[Found];
  var PR := (E.Flags shr 5) and 3;
  var Privileged := (S.SR and SRMD) <> 0;
  if (not Privileged and (PR < 2)) or (Writing and ((PR and 1) = 0)) then
  begin
    S.TEA := Address;
    S.PTEH := (S.PTEH and $FF) or (Address and $FFFFFC00);
    FFault := True;
    if Writing then
      S.EXPEVT := SH4ExcTLBProtWrite
    else
      S.EXPEVT := SH4ExcTLBProtRead;
    Exit(False);
  end;
  if Writing and ((E.Flags and 4) = 0) then
  begin
    S.TEA := Address;
    S.PTEH := (S.PTEH and $FF) or (Address and $FFFFFC00);
    FFault := True;
    S.EXPEVT := SH4ExcInitialWrite;
    Exit(False);
  end;
  Physical := Physical and $1FFFFFFF;
  FTLBEntry := Found;
end;

procedure TSH4.UpdateUTLBKey(Index: Integer);
begin
  // Even an unrelated insert could create a multiple hit. Invalidate
  // all retained searches on any array edit, including state restores.
  if FSearchGeneration = High(Cardinal) then
  begin
    FillChar(FSearch, SizeOf(FSearch), 0);
    FSQGeneration := 0;
    FSearchGeneration := 0;
  end;
  Inc(FSearchGeneration);
  var Bit := UInt64(1) shl Index;
  var OldSet := (FUTLBKey[Index] shr 12) and 63;
  FUTLBSets[OldSet] := FUTLBSets[OldSet] and not Bit;
  FUTLBLarge := FUTLBLarge and not Bit;
  var Flags := S.UTLB[Index].Flags;
  if (Flags and $100) = 0 then
  begin
    FUTLBMask[Index] := 0;
    FUTLBKey[Index] := 1;
    Exit;
  end;
  var Mask: Cardinal;
  case ((Flags shr 6) and 2) or ((Flags shr 4) and 1) of
    0:
      Mask := $FFFFFC00;
    1:
      Mask := $FFFFF000;
    2:
      Mask := $FFFF0000;
  else
    Mask := $FFF00000;
  end;
  FUTLBMask[Index] := Mask;
  FUTLBKey[Index] := S.UTLB[Index].VPN and Mask;
  if Mask >= $FFFFF000 then
  begin
    var NewSet := (FUTLBKey[Index] shr 12) and 63;
    FUTLBSets[NewSet] := FUTLBSets[NewSet] or Bit;
  end
  else
    FUTLBLarge := FUTLBLarge or Bit;
end;

procedure TSH4.UpdateUTLBKeys;
begin
  for var I := 0 to 63 do
    UpdateUTLBKey(I);
end;

procedure TSH4.AssociativeWrite(Value: Cardinal);
begin
  // UTLB address array write with A set: the valid entries that translate
  // the VPN for the ASID in Value (by the usual rules) take its V and D.
  var Shared := ((S.MMUCR and $100) <> 0) and ((S.SR and SRMD) <> 0);
  for var I := 0 to 63 do
  begin
    var E := S.UTLB[I];
    if (E.Flags and $100) = 0 then
      Continue;
    var Mask: Cardinal;
    case ((E.Flags shr 6) and 2) or ((E.Flags shr 4) and 1) of
      0:
        Mask := $FFFFFC00;
      1:
        Mask := $FFFFF000;
      2:
        Mask := $FFFF0000;
    else
      Mask := $FFF00000;
    end;
    if ((E.VPN xor Value) and Mask) <> 0 then
      Continue;
    if ((E.Flags and 2) = 0) and not Shared and (E.ASID <> (Value and $FF)) then
      Continue;
    S.UTLB[I].Flags := (E.Flags and not Cardinal($104)) or (Value and $100) or ((Value shr 7) and 4);
    UpdateUTLBKey(I);
  end;
end;

function TSH4.TLBIndex(Address: Cardinal): Integer;
begin
  // P0 (00000000..7FFFFFFF), then P3 (C0000000..DFFFFFFF); -1 elsewhere.
  if Address < $80000000 then
    Result := Integer(Address shr 12)
  else if (Address >= $C0000000) and (Address < $E0000000) then
    Result := $80000 + Integer((Address - $C0000000) shr 12)
  else
    Result := -1;
end;

procedure TSH4.TLBFill(Address, Physical: Cardinal; Writing: Boolean);
begin
  // After a successful Translate: pages mapped by entries of 4 KiB or more
  // are cached for later accesses of the same kind.
  if FTLBEntry < 0 then
    Exit;
  var Index := TLBIndex(Address);
  if Index < 0 then
    Exit;
  var E := S.UTLB[FTLBEntry];
  if (((E.Flags shr 6) and 2) or ((E.Flags shr 4) and 1)) = 0 then
    Exit;
  var Base := Physical and $1FFFF000;
  var Host: PByte := nil;
  if (Base < $1C000000) and not FVolatile[Base shr 16] then
    if Writing then
      Host := FBus.WritePages[Base shr 16]
    else
      Host := FBus.ReadPages[Base shr 16];
  if FTLBChunks = nil then
  begin
    SetLength(FTLBChunks, $A0);
    SetLength(FTLBFilled, 16384);
  end;
  if FTLBChunks[Index shr 12] = nil then
    SetLength(FTLBChunks[Index shr 12], 4096);
  var Page: PSH4TLBPage := @FTLBChunks[Index shr 12][Index and 4095];
  var ASID := Byte(S.PTEH);
  var Flags: Byte := 0;
  if ((E.Flags shr 5) and 3) < 2 then
    Flags := SH4PagePrivileged;
  if (E.Flags and 2) <> 0 then
    Flags := Flags or SH4PageShared;
  if (Page.Read = nil) and (Page.Write = nil) and (Page.Flags = 0) then
  begin
    if FTLBFilledCount < Length(FTLBFilled) then
    begin
      FTLBFilled[FTLBFilledCount] := Index;
      Inc(FTLBFilledCount);
    end
    else
      FTLBOverflow := True;
  end
  else if (Page.Phys <> Base) or (Page.ASID <> ASID) or
    ((Page.Flags and (SH4PagePrivileged or SH4PageShared)) <> Flags) then
    Page^ := Default(TSH4TLBPage);
  Page.Phys := Base;
  Page.ASID := ASID;
  Page.Flags := Page.Flags or Flags;
  if Host = nil then
  begin
    if Writing then
      Page.Flags := Page.Flags or SH4PageDeviceWrite
    else
      Page.Flags := Page.Flags or SH4PageDeviceRead;
  end
  else if Writing then
  begin
    Page.Write := Host + (Base and $FFFF);
    var G := FBus.Gens[Base shr 16];
    if G <> nil then
      Page.Gen := @G[(Base shr 12) and 15]
    else
      Page.Gen := @FSinkGens[0];
  end
  else
    Page.Read := Host + (Base and $FFFF);
end;

function TSH4.TLBPage(Address: Cardinal): PSH4TLBPage;
begin
  // The cached translation usable now, if any.
  Result := nil;
  if (FTLBChunks = nil) or ((S.MMUCR and 1) = 0) then
    Exit;
  var Index := TLBIndex(Address);
  if (Index < 0) or (FTLBChunks[Index shr 12] = nil) then
    Exit;
  Result := @FTLBChunks[Index shr 12][Index and 4095];
  // Another address space's translation, or a privileged-only page in user
  // mode (SR.MD, SRMD, clear).
  if (((Result.Flags and SH4PageShared) = 0) and (Result.ASID <> Byte(S.PTEH))) or
    (((Result.Flags and SH4PagePrivileged) <> 0) and ((S.SR and $40000000) = 0)) then
    Result := nil;
end;

procedure TSH4.TLBFlush;
begin
  if FTLBOverflow then
  begin
    for var Chunk in FTLBChunks do
      if Chunk <> nil then
        FillChar(Chunk[0], Length(Chunk) * SizeOf(TSH4TLBPage), 0);
  end
  else
    for var I := 0 to FTLBFilledCount - 1 do
      FTLBChunks[FTLBFilled[I] shr 12][FTLBFilled[I] and 4095] := Default(TSH4TLBPage);
  FTLBFilledCount := 0;
  FTLBOverflow := False;
  FastClear;
  Inc(FTLBEpoch);
end;

procedure TSH4.TLBInvalidate(const E: TSH4TLBEntry);
begin
  // The pages an entry being replaced may have cached (any ASID).
  Inc(FTLBEpoch);
  if (FTLBChunks = nil) or ((E.Flags and $100) = 0) then
    Exit;
  var Size: Cardinal;
  case ((E.Flags shr 6) and 2) or ((E.Flags shr 4) and 1) of
    0:
      Size := $400;
    1:
      Size := $1000;
    2:
      Size := $10000;
  else
    Size := $100000;
  end;
  var First := E.VPN and not (Size - 1);
  var Address := First and $FFFFF000;
  while Address - First < Size do
  begin
    var Index := TLBIndex(Address);
    if (Index >= 0) and (FTLBChunks[Index shr 12] <> nil) then
      FTLBChunks[Index shr 12][Index and 4095] := Default(TSH4TLBPage);
    if (Index >= 0) and (Index < $80000) and (FFastMaps[0] <> nil) then
      for var M := 0 to 1 do
      begin
        FFastMaps[M][Index] := nil;
        FFastWriteMaps[M][Index] := nil;
      end;
    Inc(Address, $1000);
  end;
end;

function TSH4.PhysicalAddress(virtual: Cardinal): Cardinal;
begin
  if not Translate(virtual, False, Result) then
  begin
    FFault := False;
    Result := virtual and $1FFFFFFF;
  end;
end;

function TSH4.TranslateOrFault(Address: Cardinal; Writing: Boolean; out Physical: Cardinal): Boolean;
begin
  // P4 and the operand-cache RAM are not translated.
  if (Address >= $E0000000) or (((Address and $FC000000) = $7C000000) and ((S.CCR and $21) = $21)) then
  begin
    Physical := Address and $1FFFFFFF;
    Exit(True);
  end;
  Result := Translate(Address, Writing, Physical) or not AccessFaulted;
end;

function TSH4.LoadVirtual(Address: Cardinal; Size: Integer): Cardinal;
begin
  case Size of
    1:
      Result := Read8(Address) and $FF;
    2:
      Result := Read16(Address) and $FFFF;
  else
    Result := Read32(Address);
  end;
end;

procedure TSH4.StoreVirtual(Address, Value: Cardinal; Size: Integer);
begin
  case Size of
    1:
      Write8(Address, Value);
    2:
      Write16(Address, Value);
  else
    Write32(Address, Value);
  end;
end;

function TSH4.AccessFaulted: Boolean;
begin
  Result := FFault;
  if not Result then
    Exit;
  FFault := False;
  // TLB misses have their own vector.
  var Offset: Cardinal := $100;
  if (S.EXPEVT = SH4ExcTLBMissRead) or (S.EXPEVT = SH4ExcTLBMissWrite) then
    Offset := $400;
  EnterException(S.EXPEVT, Offset, S.PC);
end;

function OCRAMOffset(Address, CCR: Cardinal): Integer; inline;
begin
  // Two 4 KiB halves selected by A12 (OIX=0) or A25 (OIX=1).
  if (CCR and $80) <> 0 then
    Result := Integer(((Address shr 13) and $1000) or (Address and $FFF))
  else
    Result := Integer(Address and $1FFF);
end;

function TSH4.TranslatedRead(Address: Cardinal; Size: Integer): UInt64;
begin
  var H: PByte := nil;
  if (FFastRead <> nil) and (Address < $80000000) then
    H := FFastRead[Address shr 12];
  if H = nil then
  begin
    var Page := TLBPage(Address);
    if Page <> nil then
    begin
      H := Page.Read;
      if (H <> nil) and (Address < $80000000) then
        FastFill(Address, H, nil);
    end;
  end;
  if (H <> nil) and ((Address and Cardinal(Size - 1)) = 0) then
  begin
    H := H + (Address and $FFF);
    case Size of
      1:
        Result := H^;
      2:
        Result := PWord(H)^;
      4:
        Result := PCardinal(H)^;
    else
      Result := PUInt64(H)^;
    end;
  end
  else
    Result := SlowRead(Address, Size);
end;

procedure TSH4.FastFill(Address: Cardinal; Host: PByte; Page: PSH4TLBPage);
begin
  // A readable page's host memory, or (Host nil) a writable page.
  if FFastMaps[0] = nil then
  begin
    for var M := 0 to 1 do
    begin
      SetLength(FFastMaps[M], High(TSH4FastPages) + 1);
      SetLength(FFastWriteMaps[M], High(TSH4FastWrites) + 1);
    end;
    SetLength(FFastFilled, 16384);
  end;
  var Mode := (S.SR shr 30) and 1;
  var Index := Address shr 12;
  var Tag := (Mode shl 31) or Index;
  if Host <> nil then
    FFastMaps[Mode][Index] := Host
  else
  begin
    FFastWriteMaps[Mode][Index] := Page;
    Tag := Tag or $40000000;
  end;
  FastSelect;
  if FFastFilledCount < Length(FFastFilled) then
  begin
    FFastFilled[FFastFilledCount] := Tag;
    Inc(FFastFilledCount);
  end
  else
    FFastOverflow := True;
end;

procedure TSH4.FastSelect;
begin
  var Mode := (S.SR shr 30) and 1;
  FFastRead := @FFastMaps[Mode][0];
  FFastWrite := @FFastWriteMaps[Mode][0];
end;

procedure TSH4.FastClear;
begin
  if FFastMaps[0] = nil then
    Exit;
  if FFastOverflow then
    for var M := 0 to 1 do
    begin
      FillChar(FFastMaps[M][0], Length(FFastMaps[M]) * SizeOf(PByte), 0);
      FillChar(FFastWriteMaps[M][0], Length(FFastWriteMaps[M]) * SizeOf(PSH4TLBPage), 0);
    end
  else
    for var I := 0 to FFastFilledCount - 1 do
    begin
      var Tag := FFastFilled[I];
      if (Tag and $40000000) = 0 then
        FFastMaps[Tag shr 31][Tag and $7FFFF] := nil
      else
        FFastWriteMaps[Tag shr 31][Tag and $7FFFF] := nil;
    end;
  FFastFilledCount := 0;
  FFastOverflow := False;
  FastSelect;
end;

procedure TSH4.WriteMiss(Address: Cardinal; Value: UInt64; Size: Integer);
begin
  // As SlowWrite does them: the word of the queue at bit 5, index at bits
  // 4..2 (a 64-bit write fills two).
  if ((Address and $FC000000) = $E0000000) and ((Address and Cardinal(Size - 1)) = 0) and not FLenient then
  begin
    Inc(FSideEffects);
    var Q := (Address shr 5) and 1;
    var Index := (Address shr 2) and 7;
    S.SQ[Q, Index] := Cardinal(Value);
    if Size = 8 then
      S.SQ[Q, (Index + 1) and 7] := Cardinal(Value shr 32);
    Exit;
  end;
  if FTLBChunks <> nil then
    TranslatedWrite(Address, Value, Size)
  else
    SlowWrite(Address, Value, Size);
end;

procedure TSH4.TranslatedWrite(Address: Cardinal; Value: UInt64; Size: Integer);
begin
  var Page: PSH4TLBPage := nil;
  if (FFastWrite <> nil) and (Address < $80000000) then
    Page := FFastWrite[Address shr 12];
  if Page = nil then
  begin
    Page := TLBPage(Address);
    if (Page <> nil) and (Page.Write <> nil) and (Address < $80000000) then
      FastFill(Address, nil, Page);
  end;
  if (Page <> nil) and (Page.Write <> nil) and ((Address and Cardinal(Size - 1)) = 0) then
  begin
    var H := Page.Write + (Address and $FFF);
    if FJournalOn then
      JournalHost(Address, H, Page.Gen, Page.Phys or (Address and $FFF), Size);
    case Size of
      1:
        H^ := Byte(Value);
      2:
        PWord(H)^ := Word(Value);
      4:
        PCardinal(H)^ := Cardinal(Value);
    else
      PUInt64(H)^ := Value;
    end;
    Inc(Page.Gen^);
  end
  else
    SlowWrite(Address, Value, Size);
end;

function TSH4.SlowRead(Address: Cardinal; Size: Integer): UInt64;
begin
  // Translated RAM first: most data accesses of programs using the MMU.
  if FTLBChunks <> nil then
  begin
    var Page := TLBPage(Address);
    if (Page <> nil) and ((Address and Cardinal(Size - 1)) = 0) then
      if Page.Read <> nil then
      begin
        var H := Page.Read + (Address and $FFF);
        case Size of
          1:
            Result := H^;
          2:
            Result := PWord(H)^;
          4:
            Result := PCardinal(H)^;
        else
          Result := PUInt64(H)^;
        end;
        Exit;
      end
      else if (Page.Flags and SH4PageDeviceRead) <> 0 then
      begin
        Inc(FSideEffects);
        var Physical := Page.Phys or (Address and $FFF);
        if Physical >= $1C000000 then
          Exit(ReadControl(Physical or $E0000000, Size));
        Exit(FBus.Read(FBus.User, Physical, Size));
      end;
  end;
  Inc(FSideEffects);
  Result := 0;
  if FLenient then
    Exit(FBus.Read(FBus.User, Address and $1FFFFFFF, Size));
  if (Address and Cardinal(Size - 1)) <> 0 then
  begin
    S.TEA := Address;
    S.EXPEVT := SH4ExcAddressRead;
    FFault := True;
    Exit;
  end;
  if Address >= $E0000000 then
  begin
    if Address < $E4000000 then
    begin
      // Store queues read back their contents.
      var Q := (Address shr 5) and 1;
      var Index := (Address shr 2) and 7;
      if Size = 8 then
        Result := S.SQ[Q, Index] or (UInt64(S.SQ[Q, (Index + 1) and 7]) shl 32)
      else
        Result := S.SQ[Q, Index];
      Exit;
    end;
    if Address >= $F0000000 then
      Exit(ReadControl(Address, Size));
    Exit;
  end;
  if ((Address and $FC000000) = $7C000000) and ((S.CCR and $21) = $21) then
  begin
    var Offset := OCRAMOffset(Address, S.CCR);
    case Size of
      1:
        Result := S.OCRAM[Offset];
      2:
        Result := PWord(@S.OCRAM[Offset])^;
      4:
        Result := PCardinal(@S.OCRAM[Offset])^;
    else
      Result := PUInt64(@S.OCRAM[Offset])^;
    end;
    Exit;
  end;
  var Physical: Cardinal;
  if not Translate(Address, False, Physical) then
    Exit;
  if FTLBEntry >= 0 then
    TLBFill(Address, Physical, False);
  if Physical >= $1C000000 then
    Exit(ReadControl(Physical or $E0000000, Size));
  var P := FBus.ReadPages[Physical shr 16];
  if P <> nil then
  begin
    P := P + (Physical and $FFFF);
    case Size of
      1:
        Result := P^;
      2:
        Result := PWord(P)^;
      4:
        Result := PCardinal(P)^;
    else
      Result := PUInt64(P)^;
    end;
    Exit;
  end;
  if FJournalOn and (Size = 4) and Assigned(StableRead) and
    ((S.MMUCR and 1 = 0) or ((Address >= $80000000) and (Address < $C0000000))) and StableRead(Physical) then
  begin
    // Cancel only this access's increment. A write anywhere in this
    // iteration prevents skipping, even if it restores the old value.
    Dec(FSideEffects);
    FIdleReadOnly := True;
  end;
  Result := FBus.Read(FBus.User, Physical, Size);
end;

procedure TSH4.SlowWrite(Address: Cardinal; Value: UInt64; Size: Integer);
begin
  // Translated RAM first: most data accesses of programs using the MMU.
  if FTLBChunks <> nil then
  begin
    var Page := TLBPage(Address);
    if (Page <> nil) and ((Address and Cardinal(Size - 1)) = 0) then
      if Page.Write <> nil then
      begin
        var H := Page.Write + (Address and $FFF);
        if FJournalOn then
          JournalHost(Address, H, Page.Gen, Page.Phys or (Address and $FFF), Size);
        case Size of
          1:
            H^ := Byte(Value);
          2:
            PWord(H)^ := Word(Value);
          4:
            PCardinal(H)^ := Cardinal(Value);
        else
          PUInt64(H)^ := Value;
        end;
        Inc(Page.Gen^);
        Exit;
      end
      else if (Page.Flags and SH4PageDeviceWrite) <> 0 then
      begin
        Inc(FSideEffects);
        var Physical := Page.Phys or (Address and $FFF);
        if Physical >= $1C000000 then
          WriteControl(Physical or $E0000000, Cardinal(Value), Size)
        else
          FBus.Write(FBus.User, Physical, Value, Size);
        Exit;
      end;
  end;
  Inc(FSideEffects);
  if FLenient then
  begin
    FBus.Write(FBus.User, Address and $1FFFFFFF, Value, Size);
    Exit;
  end;
  if (Address and Cardinal(Size - 1)) <> 0 then
  begin
    S.TEA := Address;
    S.EXPEVT := SH4ExcAddressWrite;
    FFault := True;
    Exit;
  end;
  if Address >= $E0000000 then
  begin
    if Address < $E4000000 then
    begin
      var Q := (Address shr 5) and 1;
      var Index := (Address shr 2) and 7;
      if Size = 8 then
      begin
        S.SQ[Q, Index] := Cardinal(Value);
        S.SQ[Q, (Index + 1) and 7] := Cardinal(Value shr 32);
      end
      else
        S.SQ[Q, Index] := Cardinal(Value);
      Exit;
    end;
    if Address >= $F0000000 then
      WriteControl(Address, Cardinal(Value), Size);
    Exit;
  end;
  if ((Address and $FC000000) = $7C000000) and ((S.CCR and $21) = $21) then
  begin
    var Offset := OCRAMOffset(Address, S.CCR);
    case Size of
      1:
        S.OCRAM[Offset] := Byte(Value);
      2:
        PWord(@S.OCRAM[Offset])^ := Word(Value);
      4:
        PCardinal(@S.OCRAM[Offset])^ := Cardinal(Value);
    else
      PUInt64(@S.OCRAM[Offset])^ := Value;
    end;
    Exit;
  end;
  var Physical: Cardinal;
  if not Translate(Address, True, Physical) then
    Exit;
  if FTLBEntry >= 0 then
    TLBFill(Address, Physical, True);
  if Physical >= $1C000000 then
  begin
    WriteControl(Physical or $E0000000, Cardinal(Value), Size);
    Exit;
  end;
  var P := FBus.WritePages[Physical shr 16];
  if P <> nil then
  begin
    P := P + (Physical and $FFFF);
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
    var G := FBus.Gens[Physical shr 16];
    if G <> nil then
      Inc(G[(Physical shr 12) and 15]);
    Exit;
  end;
  FBus.Write(FBus.User, Physical, Value, Size);
end;

procedure TSH4.StoreQueueFlush(Address: Cardinal);
begin
  Inc(FSideEffects);
  var Q := (Address shr 5) and 1;
  var Target: Cardinal;
  if (S.MMUCR and 1) <> 0 then
  begin
    // A vertex stream usually flushes consecutive lines of one
    // translated page. Cache only successful writes at minimum page
    // granularity. ASID, protection mode and UTLB changes force a miss.
    var Tag := (Address and $FFFFFC00) or (S.PTEH and $FF) or
      (S.MMUCR and $100) or ((S.SR and SRMD) shr 21);
    if FFastArcadeJIT and (FSQGeneration <> 0) and
      (FSQGeneration = FSearchGeneration) and (FSQTag = Tag) then
    begin
      var URC := ((S.MMUCR shr 10) and 63) + 1;
      var URB := (S.MMUCR shr 18) and 63;
      if (URC = 64) or (URC = URB) then
        URC := 0;
      S.MMUCR := (S.MMUCR and not Cardinal($FC00)) or (URC shl 10);
      Target := FSQBase or (Address and $3E0);
    end
    else
    begin
      if not Translate(Address, True, Target) then
        Exit;
      Target := Target and $1FFFFFE0;
      FSQBase := Target and $FFFFFC00;
      FSQTag := Tag;
      FSQGeneration := FSearchGeneration;
    end;
  end
  else
  begin
    var QACR := S.QACR0;
    if Q <> 0 then
      QACR := S.QACR1;
    Target := ((QACR and $1C) shl 24) or (Address and $03FFFFE0);
  end;
  var P := FBus.WritePages[Target shr 16];
  if P <> nil then
  begin
    Move(S.SQ[Q, 0], (P + (Target and $FFFF))^, 32);
    var G := FBus.Gens[Target shr 16];
    if G <> nil then
      Inc(G[(Target shr 12) and 15]);
  end
  else
    FBus.Burst(FBus.User, Target, @S.SQ[Q, 0], 8);
end;

function TSH4.ReadControl(Address: Cardinal; Size: Integer): Cardinal;
begin
  Result := 0;
  case Address shr 24 of
    $F2, $F3:
      begin
        // ITLB address/data arrays.
        var E := S.ITLB[(Address shr 8) and 3];
        if (Address shr 24) = $F2 then
          Result := (E.VPN and $FFFFFC00) or ((E.Flags shr 8) and 1) shl 8 or E.ASID
        else
          Result := (E.PPN and $1FFFFC00) or (E.Flags and $1FF);
      end;
    $F6, $F7:
      begin
        var E := S.UTLB[(Address shr 8) and 63];
        if (Address shr 24) = $F6 then
          Result := (E.VPN and $FFFFFC00) or (((E.Flags shr 2) and 1) shl 9) or (((E.Flags shr 8) and 1) shl 8) or E.ASID
        else if (Address and $00800000) = 0 then
          Result := (E.PPN and $1FFFFC00) or (E.Flags and $1FF)
        else
          Result := E.PTEA;
      end;
    $FF, $1F:
      case Address and $00FFFFFF of
        $000000:
          Result := S.PTEH;
        $000004:
          Result := S.PTEL;
        $000008:
          Result := S.TTB;
        $00000C:
          Result := S.TEA;
        $000010:
          Result := S.MMUCR;
        $000014:
          Result := S.BASRA;
        $000018:
          Result := S.BASRB;
        $00001C:
          Result := S.CCR;
        $000020:
          Result := S.TRA;
        $000024:
          Result := S.EXPEVT;
        $000028:
          Result := S.INTEVT;
        $000034:
          Result := S.PTEA;
        $000038:
          Result := S.QACR0;
        $00003C:
          Result := S.QACR1;
      else
        if Assigned(FBus.OnChipRead) then
          Result := FBus.OnChipRead(FBus.OnChipUser, (Address and $00FFFFFF) or $FF000000, Size);
      end;
  end;
  case Size of
    1:
      Result := Result and $FF;
    2:
      Result := Result and $FFFF;
  end;
end;

procedure TSH4.WriteControl(Address, Value: Cardinal; Size: Integer);
begin
  case Address shr 24 of
    $F2, $F3:
      begin
        var Index := (Address shr 8) and 3;
        if (Address shr 24) = $F2 then
        begin
          S.ITLB[Index].VPN := Value and $FFFFFC00;
          S.ITLB[Index].ASID := Value and $FF;
          S.ITLB[Index].Flags := (S.ITLB[Index].Flags and not Cardinal($100)) or ((Value and $100));
        end
        else
        begin
          S.ITLB[Index].PPN := Value and $1FFFFC00;
          S.ITLB[Index].Flags := Value and $1FF;
        end;
      end;
    $F6, $F7:
      begin
        var Index := (Address shr 8) and 63;
        if (Address shr 24) = $F6 then
        begin
          // Non-associative write (A bit 7 = 0); associative writes update V/D of the matching entry.
          if (Address and $80) = 0 then
          begin
            S.UTLB[Index].VPN := Value and $FFFFFC00;
            S.UTLB[Index].ASID := Value and $FF;
            S.UTLB[Index].Flags := (S.UTLB[Index].Flags and not Cardinal($104)) or
              (Value and $100) or ((Value shr 7) and 4);
          end
          else
            AssociativeWrite(Value);
        end
        else if (Address and $00800000) = 0 then
        begin
          S.UTLB[Index].PPN := Value and $1FFFFC00;
          S.UTLB[Index].Flags := Value and $1FF;
        end
        else
          S.UTLB[Index].PTEA := Value and $F;
        UpdateUTLBKey(Index);
        TLBFlush;
      end;
    $FF, $1F:
      case Address and $00FFFFFF of
        $000000:
          begin
            // Another address space: cached translations keep theirs (see
            // TLBPage); code blocks check their mapping again.
            if ((S.PTEH xor Value) and $FF) <> 0 then
            begin
              Inc(FTLBEpoch);
              S.PTEH := Value and $FFFFFCFF;
              FastClear;
            end;
            S.PTEH := Value and $FFFFFCFF;
          end;
        $000004:
          S.PTEL := Value and $1FFFFDFF;
        $000008:
          S.TTB := Value;
        $00000C:
          S.TEA := Value;
        $000010:
          begin
            var Old := S.MMUCR;
            // TI triggers invalidation on this write and always reads as 0.
            // Keeping it set makes later read/modify/write URC updates
            // unexpectedly invalidate every translation again.
            S.MMUCR := Value and $FCFCFF01;
            if (Value and 4) <> 0 then
            begin
              // TI: invalidate all TLB entries.
              for var I := 0 to 63 do
                S.UTLB[I].Flags := S.UTLB[I].Flags and not Cardinal($100);
              for var I := 0 to 3 do
                S.ITLB[I].Flags := S.ITLB[I].Flags and not Cardinal($100);
              UpdateUTLBKeys;
            end;
            // TI, AT or SV change what addresses map to.
            if ((Value and 4) <> 0) or (((Old xor S.MMUCR) and $101) <> 0) then
              TLBFlush;
            if ((Old xor S.MMUCR) and 1) <> 0 then
            begin
              BuildMaps;
              InvalidateBlocks;
            end;
          end;
        $000014:
          S.BASRA := Value and $FF;
        $000018:
          S.BASRB := Value and $FF;
        $00001C:
          begin
            S.CCR := Value and $000089AF;
            S.CCR := S.CCR and not Cardinal($0808); // ICI/OCI read as 0
          end;
        $000020:
          S.TRA := Value and $3FC;
        $000024:
          S.EXPEVT := Value and $FFF;
        $000028:
          S.INTEVT := Value and $FFF;
        $000034:
          S.PTEA := Value and $F;
        $000038:
          S.QACR0 := Value and $1C;
        $00003C:
          S.QACR1 := Value and $1C;
      else
        if Assigned(FBus.OnChipWrite) then
          FBus.OnChipWrite(FBus.OnChipUser, (Address and $00FFFFFF) or $FF000000, Value, Size);
      end;
  end;
end;

{ Registers }

procedure TSH4.SwapBanks;
begin
  for var I := 0 to 7 do
  begin
    var T := S.R[I];
    S.R[I] := S.RBank[I];
    S.RBank[I] := T;
  end;
end;

procedure TSH4.SwapFPBanks;
begin
  var T := S.FR;
  S.FR := S.XF;
  S.XF := T;
end;

function TSH4.GetSRValue: Cardinal;
begin
  Result := S.SR or S.T;
end;

function TSH4.SRValue: Cardinal;
begin
  Result := GetSRValue;
end;

procedure TSH4.SetSRValue(Value: Cardinal);
begin
  Value := Value and SH4SRWriteMask;
  // RB reads as 0 outside privileged mode (SingleStepTests).
  if (Value and SRMD) = 0 then
    Value := Value and not Cardinal(SRRB);
  // R0..R7 hold bank 1 only while both MD and RB are set.
  var OldBank := (S.SR and (SRMD or SRRB)) = (SRMD or SRRB);
  var NewBank := (Value and (SRMD or SRRB)) = (SRMD or SRRB);
  if OldBank <> NewBank then
    SwapBanks;
  S.T := Value and SRT;
  S.SR := Value and not Cardinal(SRT);
  if FFastRead <> nil then
    FastSelect;
end;

procedure TSH4.SetSR(Value: Cardinal);
begin
  SetSRValue(Value);
end;

procedure TSH4.SetFPSCRValue(Value: Cardinal);
begin
  Value := Value and SH4FPSCRMask;
  if ((S.FPSCR xor Value) and FPSCRFR) <> 0 then
    SwapFPBanks;
  var RoundChanged := ((S.FPSCR xor Value) and 3) <> 0;
  S.FPSCR := Value;
  if RoundChanged then
    ApplyHostRounding;
end;

procedure TSH4.SetFPSCR(Value: Cardinal);
begin
  SetFPSCRValue(Value);
end;

procedure TSH4.ApplyHostRounding;
begin
  if (S.FPSCR and 3) = 1 then
    SetRoundMode(rmTruncate)
  else
    SetRoundMode(rmNearest);
end;

function TSH4.Mode: Cardinal;
begin
  // ModeMD (SR bit 30), ModeFD (SR bit 15), ModePR and ModeSZ (FPSCR bits 19, 20).
  Result := ((S.SR shr 30) and ModeMD) or ((S.SR shr 14) and ModeFD) or ((S.FPSCR shr 17) and (ModePR or ModeSZ));
end;

procedure TSH4.EnterException(Code, Offset, ReturnPC: Cardinal);
begin
  Inc(FSideEffects);
  if Offset <> $600 then
  begin
    if ExceptionCount = 0 then
    begin
      FirstExceptionPC := ReturnPC;
      FirstExceptionCode := Code;
      FirstExceptionPR := S.PR;
    end;
    Inc(ExceptionCount);
  end;
  S.SPC := ReturnPC;
  S.SSR := GetSRValue;
  S.SGR := S.R[15];
  SetSRValue(GetSRValue or SRMD or SRRB or SRBL);
  S.PC := S.VBR + Offset;
  S.DelaySlot := False;
  S.RTEPending := False;
  S.Sleeping := False;
end;

procedure TSH4.Fault(Code: Cardinal; const I: TSH4Inst; Slot: Boolean);
begin
  // The faulting instruction (or the branch owning a delay slot) restarts.
  var At := I.Addr;
  if Slot then
    At := At - 2;
  S.EXPEVT := Code;
  var Offset: Cardinal := $100;
  if (Code = SH4ExcTLBMissRead) or (Code = SH4ExcTLBMissWrite) then
    Offset := $400;
  EnterException(Code, Offset, At);
end;

{ Decoder }

function SignExtend8(V: Cardinal): Cardinal; inline;
begin
  Result := Cardinal(Integer(ShortInt(Byte(V))));
end;

function SignExtend12(V: Cardinal): Cardinal; inline;
begin
  V := V and $FFF;
  if (V and $800) <> 0 then
    Result := V or $FFFFF000
  else
    Result := V;
end;

function SignExtend16(V: Cardinal): Cardinal; inline;
begin
  Result := Cardinal(Integer(SmallInt(Word(V))));
end;

function TSH4.Decode(Op: Word; Address, AMode: Cardinal; Slot: Boolean; out I: TSH4Inst): Boolean;
var
  K: TOp;
  N, M: Integer;
  Imm: Cardinal;
  Privileged, FPU, Branch, delayed, Ends: Boolean;
  PR, SZ: Boolean;
begin
  N := (Op shr 8) and 15;
  M := (Op shr 4) and 15;
  Imm := 0;
  K := oIllegal;
  Privileged := False;
  FPU := False;
  Branch := False;
  delayed := False;
  Ends := False;
  PR := (AMode and ModePR) <> 0;
  SZ := (AMode and ModeSZ) <> 0;
  case Op shr 12 of
    0:
      case Op and $F of
        2:
          if (M and 8) <> 0 then
          begin
            K := oSTCBANK;
            M := M and 7;
            Privileged := True;
          end
          else
            case M of
              0:
                begin
                  K := oSTCSR;
                  Privileged := True;
                end;
              1:
                K := oSTCGBR;
              2:
                begin
                  K := oSTCVBR;
                  Privileged := True;
                end;
              3:
                begin
                  K := oSTCSSR;
                  Privileged := True;
                end;
              4:
                begin
                  K := oSTCSPC;
                  Privileged := True;
                end;
            end;
        3:
          case M of
            0:
              begin
                K := oBSRF;
                Branch := True;
                delayed := True;
              end;
            2:
              begin
                K := oBRAF;
                Branch := True;
                delayed := True;
              end;
            8:
              K := oPREF;
            9, 10, 11:
              K := oOCB;
            12:
              K := oMOVCAL;
          end;
        4:
          K := oMOVBS0;
        5:
          K := oMOVWS0;
        6:
          K := oMOVLS0;
        7:
          K := oMULL;
        8:
          case Op of
            $0008:
              K := oCLRT;
            $0018:
              K := oSETT;
            $0028:
              K := oCLRMAC;
            $0038:
              begin
                K := oLDTLB;
                Privileged := True;
                Ends := True;
              end;
            $0048:
              K := oCLRS;
            $0058:
              K := oSETS;
          end;
        9:
          if Op = $0009 then
            K := oNOP
          else if Op = $0019 then
            K := oDIV0U
          else if M = 2 then
            K := oMOVT;
        10:
          case M of
            0:
              K := oSTSMACH;
            1:
              K := oSTSMACL;
            2:
              K := oSTSPR;
            3:
              begin
                K := oSTCSGR;
                Privileged := True;
              end;
            5:
              begin
                K := oSTSFPUL;
                FPU := True;
              end;
            6:
              begin
                K := oSTSFPSCR;
                FPU := True;
              end;
            15:
              begin
                K := oSTCDBR;
                Privileged := True;
              end;
          end;
        11:
          case Op of
            $000B:
              begin
                K := oRTS;
                Branch := True;
                delayed := True;
              end;
            $001B:
              begin
                K := oSLEEP;
                Privileged := True;
                Ends := True;
              end;
            $002B:
              begin
                K := oRTE;
                Privileged := True;
                Branch := True;
                delayed := True;
              end;
          end;
        12:
          K := oMOVBL0;
        13:
          K := oMOVWL0;
        14:
          K := oMOVLL0;
        15:
          K := oMACL;
      end;
    1:
      begin
        K := oMOVLS4;
        Imm := (Op and 15) * 4;
      end;
    2:
      case Op and 15 of
        0:
          K := oMOVBS;
        1:
          K := oMOVWS;
        2:
          K := oMOVLS;
        4:
          K := oMOVBM;
        5:
          K := oMOVWM;
        6:
          K := oMOVLM;
        7:
          K := oDIV0S;
        8:
          K := oTST;
        9:
          K := oAND;
        10:
          K := oXOR;
        11:
          K := oOR;
        12:
          K := oCMPSTR;
        13:
          K := oXTRCT;
        14:
          K := oMULUW;
        15:
          K := oMULSW;
      end;
    3:
      case Op and 15 of
        0:
          K := oCMPEQ;
        2:
          K := oCMPHS;
        3:
          K := oCMPGE;
        4:
          K := oDIV1;
        5:
          K := oDMULU;
        6:
          K := oCMPHI;
        7:
          K := oCMPGT;
        8:
          K := oSUB;
        10:
          K := oSUBC;
        11:
          K := oSUBV;
        12:
          K := oADD;
        13:
          K := oDMULS;
        14:
          K := oADDC;
        15:
          K := oADDV;
      end;
    4:
      case Op and 15 of
        0:
          case M of
            0:
              K := oSHLL;
            1:
              K := oDT;
            2:
              K := oSHAL;
          end;
        1:
          case M of
            0:
              K := oSHLR;
            1:
              K := oCMPPZ;
            2:
              K := oSHAR;
          end;
        2:
          case M of
            0:
              K := oSTSMMACH;
            1:
              K := oSTSMMACL;
            2:
              K := oSTSMPR;
            3:
              begin
                K := oSTCMSGR;
                Privileged := True;
              end;
            5:
              begin
                K := oSTSMFPUL;
                FPU := True;
              end;
            6:
              begin
                K := oSTSMFPSCR;
                FPU := True;
              end;
            15:
              begin
                K := oSTCMDBR;
                Privileged := True;
              end;
          end;
        3:
          if (M and 8) <> 0 then
          begin
            K := oSTCMBANK;
            M := M and 7;
            Privileged := True;
          end
          else
            case M of
              0:
                begin
                  K := oSTCMSR;
                  Privileged := True;
                end;
              1:
                K := oSTCMGBR;
              2:
                begin
                  K := oSTCMVBR;
                  Privileged := True;
                end;
              3:
                begin
                  K := oSTCMSSR;
                  Privileged := True;
                end;
              4:
                begin
                  K := oSTCMSPC;
                  Privileged := True;
                end;
            end;
        4:
          case M of
            0:
              K := oROTL;
            2:
              K := oROTCL;
          end;
        5:
          case M of
            0:
              K := oROTR;
            1:
              K := oCMPPL;
            2:
              K := oROTCR;
          end;
        6:
          case M of
            0:
              K := oLDSMMACH;
            1:
              K := oLDSMMACL;
            2:
              K := oLDSMPR;
            5:
              begin
                K := oLDSMFPUL;
                FPU := True;
              end;
            6:
              begin
                K := oLDSMFPSCR;
                FPU := True;
                Ends := True;
              end;
            15:
              begin
                K := oLDCMDBR;
                Privileged := True;
              end;
          end;
        7:
          if (M and 8) <> 0 then
          begin
            K := oLDCMBANK;
            M := M and 7;
            Privileged := True;
          end
          else
            case M of
              0:
                begin
                  K := oLDCMSR;
                  Privileged := True;
                  Ends := True;
                end;
              1:
                K := oLDCMGBR;
              2:
                begin
                  K := oLDCMVBR;
                  Privileged := True;
                end;
              3:
                begin
                  K := oLDCMSSR;
                  Privileged := True;
                end;
              4:
                begin
                  K := oLDCMSPC;
                  Privileged := True;
                end;
            end;
        8:
          case M of
            0:
              K := oSHLL2;
            1:
              K := oSHLL8;
            2:
              K := oSHLL16;
          end;
        9:
          case M of
            0:
              K := oSHLR2;
            1:
              K := oSHLR8;
            2:
              K := oSHLR16;
          end;
        10:
          case M of
            0:
              K := oLDSMACH;
            1:
              K := oLDSMACL;
            2:
              K := oLDSPR;
            5:
              begin
                K := oLDSFPUL;
                FPU := True;
              end;
            6:
              begin
                K := oLDSFPSCR;
                FPU := True;
                Ends := True;
              end;
            15:
              begin
                K := oLDCDBR;
                Privileged := True;
              end;
          end;
        11:
          case M of
            0:
              begin
                K := oJSR;
                Branch := True;
                delayed := True;
              end;
            1:
              K := oTASB;
            2:
              begin
                K := oJMP;
                Branch := True;
                delayed := True;
              end;
          end;
        12:
          K := oSHAD;
        13:
          K := oSHLD;
        14:
          if (M and 8) <> 0 then
          begin
            K := oLDCBANK;
            M := M and 7;
            Privileged := True;
          end
          else
            case M of
              0:
                begin
                  K := oLDCSR;
                  Privileged := True;
                  Ends := True;
                end;
              1:
                K := oLDCGBR;
              2:
                begin
                  K := oLDCVBR;
                  Privileged := True;
                end;
              3:
                begin
                  K := oLDCSSR;
                  Privileged := True;
                end;
              4:
                begin
                  K := oLDCSPC;
                  Privileged := True;
                end;
            end;
        15:
          K := oMACW;
      end;
    5:
      begin
        K := oMOVLL4;
        Imm := (Op and 15) * 4;
      end;
    6:
      case Op and 15 of
        0:
          K := oMOVBL;
        1:
          K := oMOVWL;
        2:
          K := oMOVLL;
        3:
          K := oMOV;
        4:
          K := oMOVBP;
        5:
          K := oMOVWP;
        6:
          K := oMOVLP;
        7:
          K := oNOT;
        8:
          K := oSWAPB;
        9:
          K := oSWAPW;
        10:
          K := oNEGC;
        11:
          K := oNEG;
        12:
          K := oEXTUB;
        13:
          K := oEXTUW;
        14:
          K := oEXTSB;
        15:
          K := oEXTSW;
      end;
    7:
      begin
        K := oADDI;
        Imm := SignExtend8(Op);
      end;
    8:
      case N of
        0:
          begin
            K := oMOVBS4;
            Imm := Op and 15;
          end;
        1:
          begin
            K := oMOVWS4;
            Imm := (Op and 15) * 2;
          end;
        4:
          begin
            K := oMOVBL4;
            Imm := Op and 15;
          end;
        5:
          begin
            K := oMOVWL4;
            Imm := (Op and 15) * 2;
          end;
        8:
          begin
            K := oCMPEQI;
            Imm := SignExtend8(Op);
          end;
        9, 11, 13, 15:
          begin
            case N of
              9:
                K := oBT;
              11:
                K := oBF;
              13:
                K := oBTS;
            else
              K := oBFS;
            end;
            Branch := True;
            delayed := N >= 13;
            Ends := not delayed;
            Imm := Address + 4 + SignExtend8(Op) * 2;
          end;
      end;
    9:
      begin
        K := oMOVWPC;
        Imm := Address + 4 + (Op and $FF) * 2;
      end;
    10, 11:
      begin
        if (Op shr 12) = 10 then
          K := oBRA
        else
          K := oBSR;
        Branch := True;
        delayed := True;
        Imm := Address + 4 + SignExtend12(Op) * 2;
      end;
    12:
      case N of
        0:
          begin
            K := oMOVBSG;
            Imm := Op and $FF;
          end;
        1:
          begin
            K := oMOVWSG;
            Imm := (Op and $FF) * 2;
          end;
        2:
          begin
            K := oMOVLSG;
            Imm := (Op and $FF) * 4;
          end;
        3:
          begin
            K := oTRAPA;
            Imm := Op and $FF;
            Branch := True;
            Ends := True;
          end;
        4:
          begin
            K := oMOVBLG;
            Imm := Op and $FF;
          end;
        5:
          begin
            K := oMOVWLG;
            Imm := (Op and $FF) * 2;
          end;
        6:
          begin
            K := oMOVLLG;
            Imm := (Op and $FF) * 4;
          end;
        7:
          begin
            K := oMOVA;
            Imm := (Address and $FFFFFFFC) + 4 + (Op and $FF) * 4;
          end;
        8:
          begin
            K := oTSTI;
            Imm := Op and $FF;
          end;
        9:
          begin
            K := oANDI;
            Imm := Op and $FF;
          end;
        10:
          begin
            K := oXORI;
            Imm := Op and $FF;
          end;
        11:
          begin
            K := oORI;
            Imm := Op and $FF;
          end;
        12:
          begin
            K := oTSTB;
            Imm := Op and $FF;
          end;
        13:
          begin
            K := oANDB;
            Imm := Op and $FF;
          end;
        14:
          begin
            K := oXORB;
            Imm := Op and $FF;
          end;
        15:
          begin
            K := oORB;
            Imm := Op and $FF;
          end;
      end;
    13:
      begin
        K := oMOVLPC;
        Imm := (Address and $FFFFFFFC) + 4 + (Op and $FF) * 4;
      end;
    14:
      begin
        K := oMOVI;
        Imm := SignExtend8(Op);
      end;
    15:
      begin
        FPU := True;
        case Op and 15 of
          0..5:
            begin
              if PR then
              begin
                case Op and 15 of
                  0:
                    K := oDADD;
                  1:
                    K := oDSUB;
                  2:
                    K := oDMUL;
                  3:
                    K := oDDIV;
                  4:
                    K := oDCMPEQ;
                else
                  K := oDCMPGT;
                end;
                N := N and 14;
                M := M and 14;
              end
              else
              begin
                case Op and 15 of
                  0:
                    K := oFADD;
                  1:
                    K := oFSUB;
                  2:
                    K := oFMUL;
                  3:
                    K := oFDIV;
                  4:
                    K := oFCMPEQ;
                else
                  K := oFCMPGT;
                end;
                N := N xor 1;
                M := M xor 1;
              end;
            end;
          6:
            if SZ then
              K := oFMOVDLD0
            else
            begin
              K := oFMOVLD0;
              N := N xor 1;
            end;
          7:
            if SZ then
              K := oFMOVDST0
            else
            begin
              K := oFMOVST0;
              M := M xor 1;
            end;
          8:
            if SZ then
              K := oFMOVDLD
            else
            begin
              K := oFMOVLD;
              N := N xor 1;
            end;
          9:
            if SZ then
              K := oFMOVDLDP
            else
            begin
              K := oFMOVLDP;
              N := N xor 1;
            end;
          10:
            if SZ then
              K := oFMOVDST
            else
            begin
              K := oFMOVST;
              M := M xor 1;
            end;
          11:
            if SZ then
              K := oFMOVDSTM
            else
            begin
              K := oFMOVSTM;
              M := M xor 1;
            end;
          12:
            if SZ then
              K := oFMOVD
            else
            begin
              K := oFMOV;
              N := N xor 1;
              M := M xor 1;
            end;
          13:
            case M of
              0:
                begin
                  K := oFSTS;
                  N := N xor 1;
                end;
              1:
                begin
                  K := oFLDS;
                  N := N xor 1;
                end;
              2:
                if PR then
                begin
                  K := oDFLOAT;
                  N := N and 14;
                end
                else
                begin
                  K := oFLOAT;
                  N := N xor 1;
                end;
              3:
                if PR then
                begin
                  K := oDFTRC;
                  N := N and 14;
                end
                else
                begin
                  K := oFTRC;
                  N := N xor 1;
                end;
              4:
                if PR then
                begin
                  K := oDNEG;
                  N := N and 14;
                end
                else
                begin
                  K := oFNEG;
                  N := N xor 1;
                end;
              5:
                if PR then
                begin
                  K := oDABS;
                  N := N and 14;
                end
                else
                begin
                  K := oFABS;
                  N := N xor 1;
                end;
              6:
                if PR then
                begin
                  K := oDSQRT;
                  N := N and 14;
                end
                else
                begin
                  K := oFSQRT;
                  N := N xor 1;
                end;
              7:
                begin
                  K := oFSRRA;
                  N := N xor 1;
                end;
              8:
                begin
                  K := oFLDI0;
                  N := N xor 1;
                end;
              9:
                begin
                  K := oFLDI1;
                  N := N xor 1;
                end;
              // Defined only for PR=1; PR=0 leaves state unchanged (SingleStepTests).
                10:
                if PR then
                begin
                  K := oFCNVSD;
                  N := N and 14;
                end
                else
                  K := oNOP;
              11:
                if PR then
                begin
                  K := oFCNVDS;
                  N := N and 14;
                end
                else
                  K := oNOP;
              14:
                begin
                  K := oFIPR;
                  N := ((Op shr 10) and 3) * 4;
                  M := ((Op shr 8) and 3) * 4;
                end;
              15:
                if (Op and $0300) = $0100 then
                begin
                  K := oFTRV;
                  N := ((Op shr 10) and 3) * 4;
                end
                else if (Op and $0100) = 0 then
                begin
                  K := oFSCA;
                  N := N and 14;
                end
                else if Op = $F3FD then
                begin
                  K := oFSCHG;
                  Ends := True;
                end
                else if Op = $FBFD then
                begin
                  K := oFRCHG;
                  Ends := True;
                end;
            end;
          14:
            begin
              K := oFMAC;
              N := N xor 1;
              M := M xor 1;
            end;
        end;
      end;
  end;

  if (K <> oIllegal) and Privileged and ((AMode and ModeMD) = 0) and not FLenient then
    K := oIllegal;
  if (K <> oIllegal) and FPU and ((AMode and ModeFD) <> 0) and not FLenient then
  begin
    if Slot then
      K := oSlotFPUDisabled
    else
      K := oFPUDisabled;
  end;
  // NAOMI runtime thunks use JMP @Rn followed by $0000 as padding.
  // Limit this compatibility behavior to delay slots on arcade boards.
  if Slot and (Op = 0) and FAllowZeroSlot then
    K := oNOP;
  if Slot and ((K = oIllegal) or Branch) then
    K := oSlotIllegal;
  if K in [oIllegal, oSlotIllegal, oFPUDisabled, oSlotFPUDisabled] then
  begin
    delayed := False;
    Ends := True;
  end;
  I.Kind := Ord(K);
  I.N := N;
  I.M := M;
  I.Imm := Imm;
  I.Addr := Address;
  I.Flags := 0;
  if Ends then
    I.Flags := I.Flags or IFEnd;
  if delayed then
    I.Flags := I.Flags or IFDelayed;
  if Slot then
    I.Flags := I.Flags or IFSlot;
  Result := delayed;
end;

{ FPU helpers }

function IsNaNBits(V: Cardinal): Boolean; inline;
begin
  Result := ((V and $7F800000) = $7F800000) and ((V and $007FFFFF) <> 0);
end;

function IsNaN64(V: UInt64): Boolean; inline;
begin
  Result := ((V and $7FF0000000000000) = $7FF0000000000000) and ((V and $000FFFFFFFFFFFFF) <> 0);
end;

function FlushBits(V: Cardinal): Cardinal; inline;
begin
  if (V and $7F800000) = 0 then
    Result := V and $80000000
  else
    Result := V;
end;

function FlushSingle(V: Single): Single; inline;
begin
  if (PCardinal(@V)^ and $7F800000) = 0 then
    PCardinal(@Result)^ := PCardinal(@V)^ and $80000000
  else
    Result := V;
end;

function SingleBits(V: Single): Cardinal; inline;
begin
  Result := PCardinal(@V)^;
end;

function BitsSingle(V: Cardinal): Single; inline;
begin
  Result := PSingle(@V)^;
end;

// Separate calls round every intermediate to single precision on x87 too.
function SingleProduct(A, B: Single): Single;
begin
  Result := A * B;
end;

// A*B is exact in double precision; the sum rounds once to double, then to single.
function FusedSingle(A, B, C: Single): Single;
begin
  Result := Double(A) * Double(B) + Double(C);
end;

function FlushDouble(V: Double): Double; inline;
begin
  if (PUInt64(@V)^ and $7FF0000000000000) = 0 then
    PUInt64(@Result)^ := PUInt64(@V)^ and $8000000000000000
  else
    Result := V;
end;

function RoundToSingle(V: Double): Single; inline;
begin
  Result := V;
end;

function SingleToInt(V: Single): Cardinal;
begin
  // FTRC: truncation; out of range and NaN saturate.
  var Bits := SingleBits(V);
  if IsNaNBits(Bits) then
    Exit($80000000);
  if V >= 2147483648.0 then
    Exit($7FFFFFFF);
  if V <= -2147483648.0 then
    Exit($80000000);
  Result := Cardinal(Integer(Trunc(V)));
end;

function DoubleToInt(V: Double): Cardinal;
begin
  var Bits := PUInt64(@V)^;
  if IsNaN64(Bits) then
    Exit($80000000);
  if V >= 2147483648.0 then
    Exit($7FFFFFFF);
  if V <= -2147483648.0 then
    Exit($80000000);
  Result := Cardinal(Integer(Trunc(V)));
end;

function Sar32(V: Cardinal; Count: Integer): Cardinal; inline;
begin
  if (V and $80000000) <> 0 then
    Result := not ((not V) shr Count)
  else
    Result := V shr Count;
end;

function SwapHalves(V: UInt64): UInt64; inline;
begin
  Result := (V shr 32) or (V shl 32);
end;

{ Executor }

procedure TSH4.Div1(N, M: Integer);
begin
  var OldQ := (S.SR shr 8) and 1;
  var MM := (S.SR shr 9) and 1;
  var Q := S.R[N] shr 31;
  var A := (S.R[N] shl 1) or S.T;
  // DIV1 Rn,Rn divides by the shifted value (SingleStepTests).
  var Divisor := S.R[M];
  if N = M then
    Divisor := A;
  var Tmp0 := A;
  var Tmp1: Cardinal;
  if OldQ = MM then
  begin
    A := A - Divisor;
    Tmp1 := Cardinal(Ord(A > Tmp0));
  end
  else
  begin
    A := A + Divisor;
    Tmp1 := Cardinal(Ord(A < Tmp0));
  end;
  // The manual's case table for old Q / M reduces to Q xor carry xor M.
  Q := Q xor Tmp1 xor MM;
  S.R[N] := A;
  S.SR := (S.SR and not Cardinal(SRQ)) or (Q shl 8);
  S.T := Cardinal(Ord(Q = MM));
end;

procedure TSH4.RotateDivide(const I: TSH4Inst);
begin
  var Pairs := Integer(I.Imm and $FFFF);
  var Ra := Integer(I.Imm shr 16);
  // A full unsigned non-restoring division. At the end of 32 pairs
  // the last quotient bit is still in T. A zero bit means that the
  // partial remainder has not been restored by adding the divisor.
  // Leave partial sequences and register aliases to the individual steps.
  if (Pairs = 32) and (TOp(I.Kind) = oROTDIV) and (Ra <> I.N) and
    (Ra <> I.M) and (I.N <> I.M) and ((S.SR and (SRQ or SRM)) = 0) and
    (S.R[I.N] = 0) and (S.R[I.M] <> 0) then
  begin
    var D := S.R[I.M];
    var Dividend := S.R[Ra];
    var Quotient := Dividend div D;
    var Rest := Dividend - Quotient * D;
    S.R[Ra] := (S.T shl 31) or (Quotient shr 1);
    S.T := Quotient and 1;
    if S.T = 0 then
    begin
      S.SR := S.SR or SRQ;
      Rest := Rest - D;
    end;
    S.R[I.N] := Rest;
    Inc(FFusedExtra, 63);
    Exit;
  end;
  for var K := 1 to Pairs do
  begin
    if TOp(I.Kind) = oDIVROT then
      Div1(I.N, I.M);
    var V := S.R[Ra];
    S.R[Ra] := (V shl 1) or S.T;
    S.T := V shr 31;
    if TOp(I.Kind) = oROTDIV then
      Div1(I.N, I.M);
  end;
  Inc(FFusedExtra, Pairs * 2 - 1);
end;

procedure TSH4.FuseBlock(Insts: PSH4Inst; var Count: Integer);

  function Plain(const I: TSH4Inst): Boolean; inline;
  begin
    Result := (I.Flags and (IFEnd or IFDelayed or IFSlot)) = 0;
  end;

begin
  // ROTCL / DIV1 pairs with the same registers become one operation.
  var Output := 0;
  var K := 0;
  while K < Count do
  begin
    var Pairs := 0;
    var First := oNOP;
    if (K + 1 < Count) and Plain(Insts[K]) and Plain(Insts[K + 1]) then
    begin
      First := TOp(Insts[K].Kind);
      var Second := TOp(Insts[K + 1].Kind);
      if ((First = oROTCL) and (Second = oDIV1)) or ((First = oDIV1) and (Second = oROTCL)) then
      begin
        Pairs := 1;
        while (K + Pairs * 2 + 1 < Count) and Plain(Insts[K + Pairs * 2]) and Plain(Insts[K + Pairs * 2 + 1]) and
          (Insts[K + Pairs * 2].Kind = Insts[K].Kind) and (Insts[K + Pairs * 2].N = Insts[K].N) and
          (Insts[K + Pairs * 2].M = Insts[K].M) and (Insts[K + Pairs * 2 + 1].Kind = Insts[K + 1].Kind) and
          (Insts[K + Pairs * 2 + 1].N = Insts[K + 1].N) and (Insts[K + Pairs * 2 + 1].M = Insts[K + 1].M) do
          Inc(Pairs);
      end;
    end;
    if Pairs >= 2 then
    begin
      var Rotate := Insts[K];
      var Divide := Insts[K + 1];
      var Fused := Rotate;
      Fused.Kind := Ord(oROTDIV);
      if First = oDIV1 then
      begin
        Rotate := Insts[K + 1];
        Divide := Insts[K];
        Fused.Kind := Ord(oDIVROT);
      end;
      Fused.N := Divide.N;
      Fused.M := Divide.M;
      Fused.Imm := Cardinal(Pairs) or (Cardinal(Rotate.N) shl 16);
      Insts[Output] := Fused;
      Inc(K, Pairs * 2);
    end
    else
    begin
      Insts[Output] := Insts[K];
      Inc(K);
    end;
    Inc(Output);
  end;
  Count := Output;
end;

function TSH4.OpNOP(I: PSH4Inst): Boolean;
begin
  Result := False;
  ;
end;

function TSH4.OpMOV(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.R[M];
end;

function TSH4.OpMOVI(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := I.Imm;
end;

function TSH4.OpMOVWPC(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  N := I.N;
  V := Read16(I.Imm);
  if FFault then
    Exit(True);
  S.R[N] := SignExtend16(V);
  Result := FFault;
end;

function TSH4.OpMOVLPC(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  N := I.N;
  V := Read32(I.Imm);
  if FFault then
    Exit(True);
  S.R[N] := V;
  Result := FFault;
end;

function TSH4.OpMOVA(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.R[0] := I.Imm;
end;

function TSH4.OpMOVBS(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write8(S.R[N], S.R[M]);
  Result := FFault;
end;

function TSH4.OpMOVWS(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write16(S.R[N], S.R[M]);
  Result := FFault;
end;

function TSH4.OpMOVLS(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write32(S.R[N], S.R[M]);
  Result := FFault;
end;

function TSH4.OpMOVBL(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read8(S.R[M]);
  if FFault then
    Exit(True);
  S.R[N] := SignExtend8(V);
  Result := FFault;
end;

function TSH4.OpMOVWL(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read16(S.R[M]);
  if FFault then
    Exit(True);
  S.R[N] := SignExtend16(V);
  Result := FFault;
end;

function TSH4.OpMOVLL(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read32(S.R[M]);
  if FFault then
    Exit(True);
  S.R[N] := V;
  Result := FFault;
end;

function TSH4.OpMOVBM(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A: Cardinal;
begin
  N := I.N;
  M := I.M;
  A := S.R[N] - 1;
  Write8(A, S.R[M]);
  if FFault then
    Exit(True);
  S.R[N] := A;
  Result := FFault;
end;

function TSH4.OpMOVWM(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A: Cardinal;
begin
  N := I.N;
  M := I.M;
  A := S.R[N] - 2;
  Write16(A, S.R[M]);
  if FFault then
    Exit(True);
  S.R[N] := A;
  Result := FFault;
end;

function TSH4.OpMOVLM(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A: Cardinal;
begin
  N := I.N;
  M := I.M;
  A := S.R[N] - 4;
  Write32(A, S.R[M]);
  if FFault then
    Exit(True);
  S.R[N] := A;
  Result := FFault;
end;

function TSH4.OpMOVBP(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read8(S.R[M]);
  if FFault then
    Exit(True);
  if N <> M then
    S.R[M] := S.R[M] + 1;
  S.R[N] := SignExtend8(V);
  Result := FFault;
end;

function TSH4.OpMOVWP(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read16(S.R[M]);
  if FFault then
    Exit(True);
  if N <> M then
    S.R[M] := S.R[M] + 2;
  S.R[N] := SignExtend16(V);
  Result := FFault;
end;

function TSH4.OpMOVLP(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read32(S.R[M]);
  if FFault then
    Exit(True);
  if N <> M then
    S.R[M] := S.R[M] + 4;
  S.R[N] := V;
  Result := FFault;
end;

function TSH4.OpMOVBS0(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write8(S.R[N] + S.R[0], S.R[M]);
  Result := FFault;
end;

function TSH4.OpMOVWS0(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write16(S.R[N] + S.R[0], S.R[M]);
  Result := FFault;
end;

function TSH4.OpMOVLS0(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write32(S.R[N] + S.R[0], S.R[M]);
  Result := FFault;
end;

function TSH4.OpMOVBL0(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read8(S.R[M] + S.R[0]);
  if FFault then
    Exit(True);
  S.R[N] := SignExtend8(V);
  Result := FFault;
end;

function TSH4.OpMOVWL0(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read16(S.R[M] + S.R[0]);
  if FFault then
    Exit(True);
  S.R[N] := SignExtend16(V);
  Result := FFault;
end;

function TSH4.OpMOVLL0(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read32(S.R[M] + S.R[0]);
  if FFault then
    Exit(True);
  S.R[N] := V;
  Result := FFault;
end;

function TSH4.OpMOVBS4(I: PSH4Inst): Boolean;
var
  M: Integer;
begin
  M := I.M;
  Write8(S.R[M] + I.Imm, S.R[0]);
  Result := FFault;
end;

function TSH4.OpMOVWS4(I: PSH4Inst): Boolean;
var
  M: Integer;
begin
  M := I.M;
  Write16(S.R[M] + I.Imm, S.R[0]);
  Result := FFault;
end;

function TSH4.OpMOVLS4(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write32(S.R[N] + I.Imm, S.R[M]);
  Result := FFault;
end;

function TSH4.OpMOVBL4(I: PSH4Inst): Boolean;
var
  M: Integer;
  V: Cardinal;
begin
  M := I.M;
  V := Read8(S.R[M] + I.Imm);
  if FFault then
    Exit(True);
  S.R[0] := SignExtend8(V);
  Result := FFault;
end;

function TSH4.OpMOVWL4(I: PSH4Inst): Boolean;
var
  M: Integer;
  V: Cardinal;
begin
  M := I.M;
  V := Read16(S.R[M] + I.Imm);
  if FFault then
    Exit(True);
  S.R[0] := SignExtend16(V);
  Result := FFault;
end;

function TSH4.OpMOVLL4(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read32(S.R[M] + I.Imm);
  if FFault then
    Exit(True);
  S.R[N] := V;
  Result := FFault;
end;

function TSH4.OpMOVBSG(I: PSH4Inst): Boolean;
begin
  Write8(S.GBR + I.Imm, S.R[0]);
  Result := FFault;
end;

function TSH4.OpMOVWSG(I: PSH4Inst): Boolean;
begin
  Write16(S.GBR + I.Imm, S.R[0]);
  Result := FFault;
end;

function TSH4.OpMOVLSG(I: PSH4Inst): Boolean;
begin
  Write32(S.GBR + I.Imm, S.R[0]);
  Result := FFault;
end;

function TSH4.OpMOVBLG(I: PSH4Inst): Boolean;
var
  V: Cardinal;
begin
  V := Read8(S.GBR + I.Imm);
  if FFault then
    Exit(True);
  S.R[0] := SignExtend8(V);
  Result := FFault;
end;

function TSH4.OpMOVWLG(I: PSH4Inst): Boolean;
var
  V: Cardinal;
begin
  V := Read16(S.GBR + I.Imm);
  if FFault then
    Exit(True);
  S.R[0] := SignExtend16(V);
  Result := FFault;
end;

function TSH4.OpMOVLLG(I: PSH4Inst): Boolean;
var
  V: Cardinal;
begin
  V := Read32(S.GBR + I.Imm);
  if FFault then
    Exit(True);
  S.R[0] := V;
  Result := FFault;
end;

function TSH4.OpMOVT(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.T;
end;

function TSH4.OpSWAPB(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  V := S.R[M];
  S.R[N] := (V and $FFFF0000) or ((V and $FF) shl 8) or ((V shr 8) and $FF);
end;

function TSH4.OpSWAPW(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  V := S.R[M];
  S.R[N] := (V shl 16) or (V shr 16);
end;

function TSH4.OpXTRCT(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := (S.R[N] shr 16) or (S.R[M] shl 16);
end;

function TSH4.OpADD(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.R[N] + S.R[M];
end;

function TSH4.OpADDI(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.R[N] + I.Imm;
end;

function TSH4.OpADDC(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A, B, V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  A := S.R[N];
  B := A + S.R[M];
  V := B + S.T;
  S.T := Cardinal(Ord((A > B) or (B > V)));
  S.R[N] := V;
end;

function TSH4.OpADDV(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A, B, V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  A := S.R[N];
  B := S.R[M];
  V := A + B;
  S.T := ((not (A xor B)) and (A xor V)) shr 31;
  S.R[N] := V;
end;

function TSH4.OpCMPEQ(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.T := Cardinal(Ord(S.R[N] = S.R[M]));
end;

function TSH4.OpCMPEQI(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.T := Cardinal(Ord(S.R[0] = I.Imm));
end;

function TSH4.OpCMPHS(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.T := Cardinal(Ord(S.R[N] >= S.R[M]));
end;

function TSH4.OpCMPGE(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.T := Cardinal(Ord(Integer(S.R[N]) >= Integer(S.R[M])));
end;

function TSH4.OpCMPHI(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.T := Cardinal(Ord(S.R[N] > S.R[M]));
end;

function TSH4.OpCMPGT(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.T := Cardinal(Ord(Integer(S.R[N]) > Integer(S.R[M])));
end;

function TSH4.OpCMPPZ(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.T := Cardinal(Ord(Integer(S.R[N]) >= 0));
end;

function TSH4.OpCMPPL(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.T := Cardinal(Ord(Integer(S.R[N]) > 0));
end;

function TSH4.OpCMPSTR(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  V := S.R[N] xor S.R[M];
  S.T := Cardinal(Ord(((V and $FF) = 0) or ((V and $FF00) = 0) or
      ((V and $FF0000) = 0) or ((V and $FF000000) = 0)));
end;

function TSH4.OpDIV0S(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  var Q := S.R[N] shr 31;
  var MM := S.R[M] shr 31;
  S.SR := (S.SR and not Cardinal(SRQ or SRM)) or (Q shl 8) or (MM shl 9);
  S.T := Q xor MM;
end;

function TSH4.OpDIV0U(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.SR := S.SR and not Cardinal(SRQ or SRM);
  S.T := 0;
end;

function TSH4.OpDIV1(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  Div1(N, M);
end;

function TSH4.OpROTDIV(I: PSH4Inst): Boolean;
begin
  Result := False;
  RotateDivide(I^);
end;

function TSH4.OpDMULS(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  P64: Int64;
begin
  Result := False;
  N := I.N;
  M := I.M;
  P64 := Int64(Integer(S.R[N])) * Int64(Integer(S.R[M]));
  S.MACH := Cardinal(UInt64(P64) shr 32);
  S.MACL := Cardinal(P64);
end;

function TSH4.OpDMULU(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V64: UInt64;
begin
  Result := False;
  N := I.N;
  M := I.M;
  V64 := UInt64(S.R[N]) * UInt64(S.R[M]);
  S.MACH := Cardinal(V64 shr 32);
  S.MACL := Cardinal(V64);
end;

function TSH4.OpDT(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  V := S.R[N] - 1;
  S.R[N] := V;
  S.T := Cardinal(Ord(V = 0));
end;

function TSH4.OpEXTSB(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := SignExtend8(S.R[M]);
end;

function TSH4.OpEXTSW(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := SignExtend16(S.R[M]);
end;

function TSH4.OpEXTUB(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.R[M] and $FF;
end;

function TSH4.OpEXTUW(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.R[M] and $FFFF;
end;

function TSH4.OpMACL(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A, B: Cardinal;
  P64: Int64;
begin
  N := I.N;
  M := I.M;
  A := Read32(S.R[N]);
  if FFault then
    Exit(True);
  B := Read32(S.R[M] + Cardinal(Ord(N = M)) * 4);
  if FFault then
    Exit(True);
  S.R[N] := S.R[N] + 4;
  S.R[M] := S.R[M] + 4;
  P64 := Int64(Integer(A)) * Int64(Integer(B));
  P64 := Int64((UInt64(S.MACH) shl 32) or S.MACL) + P64;
  if (S.SR and SRS) <> 0 then
  begin
    if P64 > Int64($00007FFFFFFFFFFF) then
      P64 := $00007FFFFFFFFFFF
    else if P64 < -Int64($0000800000000000) then
      P64 := -Int64($0000800000000000);
  end;
  S.MACH := Cardinal(UInt64(P64) shr 32);
  S.MACL := Cardinal(P64);
  Result := FFault;
end;

function TSH4.OpMACW(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A, B: Cardinal;
  P64: Int64;
begin
  N := I.N;
  M := I.M;
  A := Read16(S.R[N]);
  if FFault then
    Exit(True);
  B := Read16(S.R[M] + Cardinal(Ord(N = M)) * 2);
  if FFault then
    Exit(True);
  S.R[N] := S.R[N] + 2;
  S.R[M] := S.R[M] + 2;
  var Product := Integer(SmallInt(Word(A))) * Integer(SmallInt(Word(B)));
  if (S.SR and SRS) <> 0 then
  begin
    P64 := Int64(Integer(S.MACL)) + Product;
    if P64 > MaxInt then
      S.MACL := $7FFFFFFF
    else if P64 < -Int64(2147483648) then
      S.MACL := $80000000
    else
      S.MACL := Cardinal(Integer(P64));
  end
  else
  begin
    P64 := Int64((UInt64(S.MACH) shl 32) or S.MACL) + Product;
    S.MACH := Cardinal(UInt64(P64) shr 32);
    S.MACL := Cardinal(P64);
  end;
  Result := FFault;
end;

function TSH4.OpMULL(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.MACL := S.R[N] * S.R[M];
end;

function TSH4.OpMULSW(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.MACL := Cardinal(Integer(SmallInt(Word(S.R[N]))) * Integer(SmallInt(Word(S.R[M]))));
end;

function TSH4.OpMULUW(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.MACL := (S.R[N] and $FFFF) * (S.R[M] and $FFFF);
end;

function TSH4.OpNEG(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := 0 - S.R[M];
end;

function TSH4.OpNEGC(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A, V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  A := 0 - S.R[M];
  V := A - S.T;
  S.T := Cardinal(Ord((A <> 0) or (A < V)));
  S.R[N] := V;
end;

function TSH4.OpSUB(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.R[N] - S.R[M];
end;

function TSH4.OpSUBC(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A, B, V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  A := S.R[N];
  B := A - S.R[M];
  V := B - S.T;
  S.T := Cardinal(Ord((A < B) or (B < V)));
  S.R[N] := V;
end;

function TSH4.OpSUBV(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A, B, V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  A := S.R[N];
  B := S.R[M];
  V := A - B;
  S.T := ((A xor B) and (A xor V)) shr 31;
  S.R[N] := V;
end;

function TSH4.OpAND(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.R[N] and S.R[M];
end;

function TSH4.OpANDI(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.R[0] := S.R[0] and I.Imm;
end;

function TSH4.OpANDB(I: PSH4Inst): Boolean;
var
  A, V: Cardinal;
begin
  A := S.GBR + S.R[0];
  V := Read8(A);
  if FFault then
    Exit(True);
  case TOp(I.Kind) of
    oANDB:
      Write8(A, V and I.Imm);
    oORB:
      Write8(A, V or I.Imm);
    oXORB:
      Write8(A, V xor I.Imm);
  else
    S.T := Cardinal(Ord((V and I.Imm) = 0));
  end;
  Result := FFault;
end;

function TSH4.OpNOT(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := not S.R[M];
end;

function TSH4.OpOR(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.R[N] or S.R[M];
end;

function TSH4.OpORI(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.R[0] := S.R[0] or I.Imm;
end;

function TSH4.OpTASB(I: PSH4Inst): Boolean;
var
  N: Integer;
  A, V: Cardinal;
begin
  N := I.N;
  A := S.R[N];
  V := Read8(A);
  if FFault then
    Exit(True);
  Write8(A, V or $80);
  if FFault then
    Exit(True);
  S.T := Cardinal(Ord(V = 0));
  Result := FFault;
end;

function TSH4.OpTST(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.T := Cardinal(Ord((S.R[N] and S.R[M]) = 0));
end;

function TSH4.OpTSTI(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.T := Cardinal(Ord((S.R[0] and I.Imm) = 0));
end;

function TSH4.OpXOR(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.R[N] xor S.R[M];
end;

function TSH4.OpXORI(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.R[0] := S.R[0] xor I.Imm;
end;

function TSH4.OpROTL(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  V := S.R[N];
  S.T := V shr 31;
  S.R[N] := (V shl 1) or S.T;
end;

function TSH4.OpROTR(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  V := S.R[N];
  S.T := V and 1;
  S.R[N] := (V shr 1) or (S.T shl 31);
end;

function TSH4.OpROTCL(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  V := S.R[N];
  S.R[N] := (V shl 1) or S.T;
  S.T := V shr 31;
end;

function TSH4.OpROTCR(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  V := S.R[N];
  S.R[N] := (V shr 1) or (S.T shl 31);
  S.T := V and 1;
end;

function TSH4.OpSHAD(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  B, V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  B := S.R[M];
  V := S.R[N];
  if Integer(B) >= 0 then
    S.R[N] := V shl (B and 31)
  else if (B and 31) = 0 then
    S.R[N] := Sar32(V, 31)
  else
    S.R[N] := Sar32(V, ((not B) and 31) + 1);
end;

function TSH4.OpSHLD(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  B, V: Cardinal;
begin
  Result := False;
  N := I.N;
  M := I.M;
  B := S.R[M];
  V := S.R[N];
  if Integer(B) >= 0 then
    S.R[N] := V shl (B and 31)
  else if (B and 31) = 0 then
    S.R[N] := 0
  else
    S.R[N] := V shr (((not B) and 31) + 1);
end;

function TSH4.OpSHAL(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  V := S.R[N];
  S.T := V shr 31;
  S.R[N] := V shl 1;
end;

function TSH4.OpSHAR(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  V := S.R[N];
  S.T := V and 1;
  S.R[N] := Sar32(V, 1);
end;

function TSH4.OpSHLL2(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.R[N] shl 2;
end;

function TSH4.OpSHLL8(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.R[N] shl 8;
end;

function TSH4.OpSHLL16(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.R[N] shl 16;
end;

function TSH4.OpSHLR(I: PSH4Inst): Boolean;
var
  N: Integer;
  V: Cardinal;
begin
  Result := False;
  N := I.N;
  V := S.R[N];
  S.T := V and 1;
  S.R[N] := V shr 1;
end;

function TSH4.OpSHLR2(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.R[N] shr 2;
end;

function TSH4.OpSHLR8(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.R[N] shr 8;
end;

function TSH4.OpSHLR16(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.R[N] shr 16;
end;

function TSH4.OpBF(I: PSH4Inst): Boolean;
begin
  Result := False;
  if S.T = 0 then
  begin
    FJumped := True;
    FJumpTarget := I.Imm;
  end;
end;

function TSH4.OpBT(I: PSH4Inst): Boolean;
begin
  Result := False;
  if S.T <> 0 then
  begin
    FJumped := True;
    FJumpTarget := I.Imm;
  end;
end;

function TSH4.OpBFS(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.DelaySlot := True;
  if S.T = 0 then
    S.DelayTarget := I.Imm
  else
    S.DelayTarget := I.Addr + 4;
end;

function TSH4.OpBTS(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.DelaySlot := True;
  if S.T <> 0 then
    S.DelayTarget := I.Imm
  else
    S.DelayTarget := I.Addr + 4;
end;

function TSH4.OpBRA(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.DelaySlot := True;
  S.DelayTarget := I.Imm;
end;

function TSH4.OpBSR(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.PR := I.Addr + 4;
  S.DelaySlot := True;
  S.DelayTarget := I.Imm;
end;

function TSH4.OpBRAF(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.DelaySlot := True;
  S.DelayTarget := I.Addr + 4 + S.R[N];
end;

function TSH4.OpBSRF(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.DelaySlot := True;
  S.DelayTarget := I.Addr + 4 + S.R[N];
  S.PR := I.Addr + 4;
end;

function TSH4.OpJMP(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.DelaySlot := True;
  S.DelayTarget := S.R[N];
end;

function TSH4.OpJSR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.DelaySlot := True;
  S.DelayTarget := S.R[N];
  S.PR := I.Addr + 4;
end;

function TSH4.OpRTS(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.DelaySlot := True;
  S.DelayTarget := S.PR;
end;

function TSH4.OpRTE(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.DelaySlot := True;
  S.DelayTarget := S.SPC;
  S.RTEPending := True;
  S.RTESR := S.SSR;
end;

function TSH4.OpCLRMAC(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.MACH := 0;
  S.MACL := 0;
end;

function TSH4.OpCLRS(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.SR := S.SR and not Cardinal(SRS);
end;

function TSH4.OpCLRT(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.T := 0;
end;

function TSH4.OpSETS(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.SR := S.SR or SRS;
end;

function TSH4.OpSETT(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.T := 1;
end;

function TSH4.OpLDTLB(I: PSH4Inst): Boolean;
begin
  Result := False;
  var Index := (S.MMUCR shr 10) and 63;
  // Pages cached from the entry being replaced; code blocks recheck their
  // translation (see BlockMapped).
  TLBInvalidate(S.UTLB[Index]);
  S.UTLB[Index].VPN := S.PTEH and $FFFFFC00;
  S.UTLB[Index].ASID := S.PTEH and $FF;
  S.UTLB[Index].PPN := S.PTEL and $1FFFFC00;
  S.UTLB[Index].Flags := S.PTEL and $1FF;
  S.UTLB[Index].PTEA := S.PTEA and $F;
  UpdateUTLBKey(Index);
end;

function TSH4.OpMOVCAL(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  N := I.N;
  Write32(S.R[N], S.R[0]);
  Result := FFault;
end;

function TSH4.OpPREF(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  N := I.N;
  if (S.R[N] and $FC000000) = $E0000000 then
    StoreQueueFlush(S.R[N]);
  Result := FFault;
end;

function TSH4.OpSLEEP(I: PSH4Inst): Boolean;
begin
  Result := False;
  // PC stays on SLEEP; an accepted interrupt returns past it.
  S.Sleeping := True;
  FJumped := True;
  FJumpTarget := I.Addr;
end;

function TSH4.OpTRAPA(I: PSH4Inst): Boolean;
begin
  S.TRA := I.Imm shl 2;
  S.EXPEVT := SH4ExcTrap;
  EnterException(SH4ExcTrap, $100, I.Addr + 2);
  FStop := StopTrap;
  Exit(True);
end;

function TSH4.OpLDCSR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  SetSRValue(S.R[N]);
end;

function TSH4.OpLDCGBR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.GBR := S.R[N];
end;

function TSH4.OpLDCVBR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.VBR := S.R[N];
end;

function TSH4.OpLDCSSR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.SSR := S.R[N];
end;

function TSH4.OpLDCSPC(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.SPC := S.R[N];
end;

function TSH4.OpLDCDBR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.DBR := S.R[N];
end;

function TSH4.OpLDCBANK(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.RBank[M] := S.R[N];
end;

function TSH4.OpLDCMSR(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read32(S.R[N]);
  if FFault then
    Exit(True);
  S.R[N] := S.R[N] + 4;
  case TOp(I.Kind) of
    oLDCMSR:
      SetSRValue(V);
    oLDCMGBR:
      S.GBR := V;
    oLDCMVBR:
      S.VBR := V;
    oLDCMSSR:
      S.SSR := V;
    oLDCMSPC:
      S.SPC := V;
    oLDCMDBR:
      S.DBR := V;
    oLDCMBANK:
      S.RBank[M] := V;
    oLDSMMACH:
      S.MACH := V;
    oLDSMMACL:
      S.MACL := V;
    oLDSMPR:
      S.PR := V;
    oLDSMFPUL:
      S.FPUL := V;
  else
    begin
      SetFPSCRValue(V);
    end;
  end;
  Result := FFault;
end;

function TSH4.OpLDSMACH(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.MACH := S.R[N];
end;

function TSH4.OpLDSMACL(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.MACL := S.R[N];
end;

function TSH4.OpLDSPR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.PR := S.R[N];
end;

function TSH4.OpSTCSR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := GetSRValue;
end;

function TSH4.OpSTCGBR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.GBR;
end;

function TSH4.OpSTCVBR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.VBR;
end;

function TSH4.OpSTCSSR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.SSR;
end;

function TSH4.OpSTCSPC(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.SPC;
end;

function TSH4.OpSTCSGR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.SGR;
end;

function TSH4.OpSTCDBR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.DBR;
end;

function TSH4.OpSTCBANK(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  S.R[N] := S.RBank[M];
end;

function TSH4.OpSTCMSR(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A, V: Cardinal;
begin
  N := I.N;
  M := I.M;
  case TOp(I.Kind) of
    oSTCMSR:
      V := GetSRValue;
    oSTCMGBR:
      V := S.GBR;
    oSTCMVBR:
      V := S.VBR;
    oSTCMSSR:
      V := S.SSR;
    oSTCMSPC:
      V := S.SPC;
    oSTCMSGR:
      V := S.SGR;
    oSTCMDBR:
      V := S.DBR;
    oSTCMBANK:
      V := S.RBank[M];
    oSTSMMACH:
      V := S.MACH;
    oSTSMMACL:
      V := S.MACL;
    oSTSMPR:
      V := S.PR;
    oSTSMFPUL:
      V := S.FPUL;
  else
    V := S.FPSCR;
  end;
  A := S.R[N] - 4;
  Write32(A, V);
  if FFault then
    Exit(True);
  S.R[N] := A;
  Result := FFault;
end;

function TSH4.OpSTSMACH(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.MACH;
end;

function TSH4.OpSTSMACL(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.MACL;
end;

function TSH4.OpSTSPR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.PR;
end;

function TSH4.OpLDSFPSCR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  SetFPSCRValue(S.R[N]);
end;

function TSH4.OpLDSFPUL(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FPUL := S.R[N];
end;

function TSH4.OpSTSFPSCR(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.FPSCR;
end;

function TSH4.OpSTSFPUL(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.R[N] := S.FPUL;
end;

function TSH4.OpFMOV(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  // Single-precision moves; register numbers are pre-xored (see TSH4State).
  S.FR.U[N] := S.FR.U[M];
end;

function TSH4.OpFMOVLD(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read32(S.R[M]);
  if FFault then
    Exit(True);
  S.FR.U[N] := V;
  Result := FFault;
end;

function TSH4.OpFMOVLD0(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read32(S.R[M] + S.R[0]);
  if FFault then
    Exit(True);
  S.FR.U[N] := V;
  Result := FFault;
end;

function TSH4.OpFMOVLDP(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V: Cardinal;
begin
  N := I.N;
  M := I.M;
  V := Read32(S.R[M]);
  if FFault then
    Exit(True);
  S.R[M] := S.R[M] + 4;
  S.FR.U[N] := V;
  Result := FFault;
end;

function TSH4.OpFMOVST(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write32(S.R[N], S.FR.U[M]);
  Result := FFault;
end;

function TSH4.OpFMOVST0(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  N := I.N;
  M := I.M;
  Write32(S.R[N] + S.R[0], S.FR.U[M]);
  Result := FFault;
end;

function TSH4.OpFMOVSTM(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A: Cardinal;
begin
  N := I.N;
  M := I.M;
  A := S.R[N] - 4;
  Write32(A, S.FR.U[M]);
  if FFault then
    Exit(True);
  S.R[N] := A;
  Result := FFault;
end;

function TSH4.OpFMOVD(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  V64: UInt64;
begin
  Result := False;
  N := I.N;
  M := I.M;
  // Pair moves (SZ=1): odd register numbers select XD.
  if (M and 1) = 0 then
    V64 := S.FR.Q[M shr 1]
  else
    V64 := S.XF.Q[M shr 1];
  if (N and 1) = 0 then
    S.FR.Q[N shr 1] := V64
  else
    S.XF.Q[N shr 1] := V64;
end;

function TSH4.OpFMOVDLD(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A: Cardinal;
  V64: UInt64;
begin
  N := I.N;
  M := I.M;
  A := S.R[M];
  if TOp(I.Kind) = oFMOVDLD0 then
    A := A + S.R[0];
  V64 := Read64(A);
  if FFault then
    Exit(True);
  if TOp(I.Kind) = oFMOVDLDP then
    S.R[M] := S.R[M] + 8;
  if (N and 1) = 0 then
    S.FR.Q[N shr 1] := SwapHalves(V64)
  else
    S.XF.Q[N shr 1] := SwapHalves(V64);
  Result := FFault;
end;

function TSH4.OpFMOVDST(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  A: Cardinal;
  V64: UInt64;
begin
  N := I.N;
  M := I.M;
  if (M and 1) = 0 then
    V64 := SwapHalves(S.FR.Q[M shr 1])
  else
    V64 := SwapHalves(S.XF.Q[M shr 1]);
  A := S.R[N];
  case TOp(I.Kind) of
    oFMOVDST0:
      A := A + S.R[0];
    oFMOVDSTM:
      A := A - 8;
  end;
  Write64(A, V64);
  if FFault then
    Exit(True);
  if TOp(I.Kind) = oFMOVDSTM then
    S.R[N] := A;
  Result := FFault;
end;

function TSH4.OpFLDI0(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.U[N] := 0;
end;

function TSH4.OpFLDI1(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.U[N] := $3F800000;
end;

function TSH4.OpFLDS(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FPUL := S.FR.U[N];
end;

function TSH4.OpFSTS(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.U[N] := S.FPUL;
end;

function NormalOrZero(Value: Cardinal): Boolean; inline;
begin
  var Magnitude := Value and $7FFFFFFF;
  Result := (Magnitude = 0) or ((Magnitude >= $00800000) and (Magnitude < $7F800000));
end;

{$IF Defined(CPUX64) or Defined(CPUARM64)}
// Common finite single-precision arithmetic, one handler per instruction: no
// enabled traps and no denormal, infinite or NaN operands. Its only status is
// inexact, known exactly without host status where arithmetic is binary64
// (no extended intermediates): products of single operands, the check of a
// quotient and sums of operands at most 28 binades apart are exact in double
// precision. Results near the range limits, underflows to zero and division
// by zero take the complete atomic path.
function TSH4.OpFPUChecked(I: PSH4Inst): Boolean;
begin
  // Double precision and conversions; single precision has its own handlers.
  Result := OpFPUCheckedSlow(I);
end;

function TSH4.FinishChecked(I: PSH4Inst; OldFPSCR: Cardinal; Value: Single; Inexact: Boolean): Boolean;
begin
  var Bits := SingleBits(Value);
  var Exponent := (Bits shr 23) and $FF;
  if ((Bits and $7FFFFFFF) <> 0) and ((Exponent < 2) or (Exponent > 253)) then
    Exit(OpFPUCheckedSlow(I));
  S.FR.U[I.N] := Bits;
  var Events := Cardinal(Ord(Inexact));
  S.FPSCR := (OldFPSCR and not Cardinal($3F000)) or (Events shl 12) or (Events shl 2);
  Result := False;
end;

// Further apart than 28 binades, normal operands never sum exactly in single
// precision; closer ones sum exactly in double precision.
function SumInexact(X, Y: Cardinal; Value: Single; Exact: Double): Boolean; inline;
begin
  if ((X and $7FFFFFFF) <> 0) and ((Y and $7FFFFFFF) <> 0) and
    (Abs(Integer((X shr 23) and $FF) - Integer((Y shr 23) and $FF)) > 28) then
    Result := True
  else
    Result := Double(Value) <> Exact;
end;

function TSH4.OpFADDChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if ((OldFPSCR and $F80) <> 0) or not NormalOrZero(X) or not NormalOrZero(Y) then
    Exit(OpFPUCheckedSlow(I));
  var A: Single := BitsSingle(X);
  var B: Single := BitsSingle(Y);
  var Value: Single := A + B;
  Result := FinishChecked(I, OldFPSCR, Value, SumInexact(X, Y, Value, Double(A) + Double(B)));
end;

function TSH4.OpFSUBChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if ((OldFPSCR and $F80) <> 0) or not NormalOrZero(X) or not NormalOrZero(Y) then
    Exit(OpFPUCheckedSlow(I));
  var A: Single := BitsSingle(X);
  var B: Single := BitsSingle(Y);
  var Value: Single := A - B;
  Result := FinishChecked(I, OldFPSCR, Value, SumInexact(X, Y, Value, Double(A) - Double(B)));
end;

function TSH4.OpFMULChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if ((OldFPSCR and $F80) <> 0) or not NormalOrZero(X) or not NormalOrZero(Y) then
    Exit(OpFPUCheckedSlow(I));
  var A: Single := BitsSingle(X);
  var B: Single := BitsSingle(Y);
  var Value: Single := A * B;
  if (Value = 0) and (A <> 0) and (B <> 0) then
    Exit(OpFPUCheckedSlow(I));
  Result := FinishChecked(I, OldFPSCR, Value, Double(Value) <> Double(A) * Double(B));
end;

function TSH4.OpFDIVChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if ((OldFPSCR and $F80) <> 0) or not NormalOrZero(X) or not NormalOrZero(Y) or ((Y and $7FFFFFFF) = 0) then
    Exit(OpFPUCheckedSlow(I));
  var A: Single := BitsSingle(X);
  var B: Single := BitsSingle(Y);
  var Value: Single := A / B;
  if (Value = 0) and (A <> 0) then
    Exit(OpFPUCheckedSlow(I));
  Result := FinishChecked(I, OldFPSCR, Value, Double(Value) * Double(B) <> Double(A));
end;

function TSH4.OpFMACChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if ((OldFPSCR and $F80) <> 0) or not NormalOrZero(X) or not NormalOrZero(Y) or not NormalOrZero(S.FR.U[1]) then
    Exit(OpFPUCheckedSlow(I));
  // The exact product's sum rounds to double, then to single. Typed:
  // inferred variables would be Extended on Linux x64.
  var Product: Double := Double(S.FR.S[1]) * Double(BitsSingle(Y));
  var Addend: Double := BitsSingle(X);
  var Sum: Double := Product + Addend;
  var Value: Single := RoundToSingle(Sum);
  if (Value = 0) and (Sum <> 0) then
    Exit(OpFPUCheckedSlow(I));
  // In either rounding mode an inexact Sum differs from the exact sum by a
  // nonzero multiple of the finer operand's unit, so subtracting the other
  // operand cannot give the finer one back.
  var Exact := (Sum - Product = Addend) and (Sum - Addend = Product);
  Result := FinishChecked(I, OldFPSCR, Value, not Exact or (Double(Value) <> Sum));
end;

function TSH4.OpFCMPEQChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if ((OldFPSCR and $F80) <> 0) or not NormalOrZero(X) or not NormalOrZero(Y) then
    Exit(OpFPUCheckedSlow(I));
  S.T := Cardinal(Ord(BitsSingle(X) = BitsSingle(Y)));
  S.FPSCR := OldFPSCR and not Cardinal($3F000);
  Result := False;
end;

function TSH4.OpFCMPGTChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if ((OldFPSCR and $F80) <> 0) or not NormalOrZero(X) or not NormalOrZero(Y) then
    Exit(OpFPUCheckedSlow(I));
  S.T := Cardinal(Ord(BitsSingle(X) > BitsSingle(Y)));
  S.FPSCR := OldFPSCR and not Cardinal($3F000);
  Result := False;
end;

function TSH4.OpFSQRTChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var X := S.FR.U[I.N];
  if ((OldFPSCR and $F80) <> 0) or not NormalOrZero(X) or (X > $80000000) then
    Exit(OpFPUCheckedSlow(I));
  var F: Single := BitsSingle(X);
  var Value: Single := RoundToSingle(Sqrt(Double(F)));
  Result := FinishChecked(I, OldFPSCR, Value, Double(Value) * Double(Value) <> Double(F));
end;

function TSH4.OpFLOATChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  if (OldFPSCR and $F80) <> 0 then
    Exit(OpFPUCheckedSlow(I));
  var Source := Integer(S.FPUL);
  var Value: Single := Source;
  Result := FinishChecked(I, OldFPSCR, Value, Double(Value) <> Double(Source));
end;

function TSH4.OpFTRCChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  var F: Single := S.FR.S[I.N];
  if ((OldFPSCR and $F80) <> 0) or not ((F >= -2147483648.0) and (F < 2147483648.0)) then
    Exit(OpFPUCheckedSlow(I));
  // In range FTRC signals nothing (denormal operands truncate to zero).
  S.FPUL := Cardinal(Integer(Trunc(F)));
  S.FPSCR := OldFPSCR and not Cardinal($3F000);
  Result := False;
end;
{$ELSE}
// Common finite single-precision arithmetic has no operand normalization or
// enabled traps. Keep its destination local instead of copying the FP bank.
// Exceptional inputs/results still use the complete atomic exception path.

function TSH4.OpFPUChecked(I: PSH4Inst): Boolean;
begin
  var OldFPSCR := S.FPSCR;
  if (OldFPSCR and $F80) <> 0 then
    Exit(OpFPUCheckedSlow(I));
  var K := TOp(I.Kind);
  case K of
    oFADD, oFSUB, oFMUL, oFDIV, oFCMPEQ, oFCMPGT:
      if not NormalOrZero(S.FR.U[I.N]) or not NormalOrZero(S.FR.U[I.M]) then
        Exit(OpFPUCheckedSlow(I));
    oFMAC:
      if not NormalOrZero(S.FR.U[I.N]) or not NormalOrZero(S.FR.U[I.M]) or not NormalOrZero(S.FR.U[1]) then
        Exit(OpFPUCheckedSlow(I));
  else
    Exit(OpFPUCheckedSlow(I));
  end;
  if K in [oFCMPEQ, oFCMPGT] then
  begin
    if K = oFCMPEQ then
      S.T := Cardinal(Ord(S.FR.S[I.N] = S.FR.S[I.M]))
    else
      S.T := Cardinal(Ord(S.FR.S[I.N] > S.FR.S[I.M]));
    S.FPSCR := OldFPSCR and not Cardinal($3F000);
    Exit(False);
  end;
  var Saved := S.FR.U[I.N];
  FSetExceptFlag(0);
  // The guarded operands need no DN flushing. Use the same Pascal arithmetic
  // directly, without an indirect raw-handler call or temporary FPSCR writes.
  case K of
    oFADD:
      S.FR.S[I.N] := S.FR.S[I.N] + S.FR.S[I.M];
    oFSUB:
      S.FR.S[I.N] := S.FR.S[I.N] - S.FR.S[I.M];
    oFMUL:
      S.FR.S[I.N] := S.FR.S[I.N] * S.FR.S[I.M];
    oFDIV:
      S.FR.S[I.N] := S.FR.S[I.N] / S.FR.S[I.M];
    oFMAC:
      begin
        var V: Extended := Double(S.FR.S[1]) * Double(S.FR.S[I.M]) + Double(S.FR.S[I.N]);
        S.FR.S[I.N] := RoundToSingle(V);
      end;
  end;
  var HostFlags := FGetExceptFlag;
  var Ordinary := (HostFlags and (feeINVALID or feeDIVBYZERO or feeOVERFLOW or feeUNDERFLOW)) = 0;
  Ordinary := Ordinary and NormalOrZero(S.FR.U[I.N]);
  if Ordinary then
  begin
    var Events: Cardinal := Ord((HostFlags and feeINEXACT) <> 0);
    S.FPSCR := (OldFPSCR and not Cardinal($3F000)) or (Events shl 12) or (Events shl 2);
    Exit(False);
  end;
  S.FR.U[I.N] := Saved;
  Result := OpFPUCheckedSlow(I);
end;
{$ENDIF}

function TSH4.OpFPUCheckedSlow(I: PSH4Inst): Boolean;
const
  EventI = 1;
  EventU = 2;
  EventO = 4;
  EventZ = 8;
  EventV = 16;
  EventE = 32;
var
  DN, AnyNaN, AnySNaN, AnyDenormal: Boolean;

  procedure InputSingle(var Bits: Cardinal);
  begin
    if IsNaNBits(Bits) then
    begin
      AnyNaN := True;
      // SH-4's signaling bit has the opposite sense to the host's. Let the
      // host propagate a quiet NaN; detect guest signaling operands here.
      AnySNaN := AnySNaN or ((Bits and $00400000) <> 0);
      Bits := Bits or $00400000;
    end
    else if ((Bits and $7F800000) = 0) and ((Bits and $7FFFFF) <> 0) then
    begin
      AnyDenormal := True;
      if DN then
        Bits := Bits and $80000000;
    end;
  end;

  procedure InputDouble(var Bits: UInt64);
  begin
    if IsNaN64(Bits) then
    begin
      AnyNaN := True;
      AnySNaN := AnySNaN or ((Bits and $0008000000000000) <> 0);
      Bits := Bits or $0008000000000000;
    end
    else if ((Bits and $7FF0000000000000) = 0) and ((Bits and $FFFFFFFFFFFFF) <> 0) then
    begin
      AnyDenormal := True;
      if DN then
        Bits := Bits and $8000000000000000;
    end;
  end;

  procedure OutputSingle(var Bits: Cardinal; var Events: Cardinal);
  begin
    if IsNaNBits(Bits) then
      Bits := $7FBFFFFF
    else if DN and ((Bits and $7F800000) = 0) and ((Bits and $7FFFFF) <> 0) then
    begin
      Bits := Bits and $80000000;
      Events := Events or EventU or EventI;
    end;
  end;

  procedure OutputDouble(var Bits: UInt64; var Events: Cardinal);
  begin
    if IsNaN64(Bits) then
      Bits := $7FF7FFFFFFFFFFFF
    else if DN and ((Bits and $7FF0000000000000) = 0) and ((Bits and $FFFFFFFFFFFFF) <> 0) then
    begin
      Bits := Bits and $8000000000000000;
      Events := Events or EventU or EventI;
    end;
  end;

begin
  var K := TOp(I.Kind);
  var OldFPSCR := S.FPSCR;
  var SavedFR := S.FR;
  var SavedFPUL := S.FPUL;
  var SavedT := S.T;
  DN := (OldFPSCR and FPSCRDN) <> 0;
  AnyNaN := False;
  AnySNaN := False;
  AnyDenormal := False;
  var DoubleInput := K in [oDADD, oDSUB, oDMUL, oDDIV, oDSQRT,
      oDCMPEQ, oDCMPGT, oDFTRC, oFCNVDS];
  var DoubleOutput := K in [oDADD, oDSUB, oDMUL, oDDIV, oDSQRT, oDFLOAT, oFCNVSD];
  var Compare := K in [oFCMPEQ, oFCMPGT, oDCMPEQ, oDCMPGT];
  var ToInteger := K in [oFTRC, oDFTRC];
  var ToFPUL := ToInteger or (K = oFCNVDS);
  var InputMask: Cardinal := 0;
  var OutputMask: Cardinal := Cardinal(1) shl I.N;
  case K of
    oFADD, oFSUB, oFMUL, oFDIV, oFCMPEQ, oFCMPGT, oDADD, oDSUB, oDMUL, oDDIV, oDCMPEQ, oDCMPGT:
      InputMask := (Cardinal(1) shl I.N) or (Cardinal(1) shl I.M);
    oFMAC:
      InputMask := (Cardinal(1) shl I.N) or (Cardinal(1) shl I.M) or 2;
    oFSQRT, oFTRC, oDSQRT, oDFTRC, oFCNVDS:
      InputMask := Cardinal(1) shl I.N;
    oFCNVSD:
      InputSingle(S.FPUL);
  end;
  if DoubleInput then
  begin
    InputDouble(S.FR.Q[I.N shr 1]);
    if (K in [oDADD, oDSUB, oDMUL, oDDIV, oDCMPEQ, oDCMPGT]) and (I.M <> I.N) then
      InputDouble(S.FR.Q[I.M shr 1]);
  end
  else if InputMask <> 0 then
  begin
    InputSingle(S.FR.U[I.N]);
    if (K in [oFADD, oFSUB, oFMUL, oFDIV, oFMAC, oFCMPEQ, oFCMPGT]) and (I.M <> I.N) then
      InputSingle(S.FR.U[I.M]);
    if (K = oFMAC) and (I.N <> 1) and (I.M <> 1) then
      InputSingle(S.FR.U[1]);
  end;

  // Inputs have already been normalized. Keep the unflushed result until
  // its underflow can be recorded, and isolate status from prior host work.
  S.FPSCR := OldFPSCR and not Cardinal(FPSCRDN);
  FSetExceptFlag(0);
  SH4FPOps[K](Self, I);
  var HostFlags := FGetExceptFlag;
  var Events: Cardinal := 0;
  if (HostFlags and feeINEXACT) <> 0 then
    Events := Events or EventI;
  if (HostFlags and feeUNDERFLOW) <> 0 then
    Events := Events or EventU;
  if (HostFlags and feeOVERFLOW) <> 0 then
    Events := Events or EventO;
  if (HostFlags and feeDIVBYZERO) <> 0 then
    Events := Events or EventZ;
  if ((HostFlags and feeINVALID) <> 0) or AnySNaN then
    Events := Events or EventV;
  // Some host Sqrt helpers return NaN without preserving FE_INVALID (Linux
  // Delphi RTL). Classify negative normal/infinite inputs explicitly; guest
  // exception semantics must not depend on the host math library's flags.
  if (K = oFSQRT) and ((SavedFR.U[I.N] and $80000000) <> 0) and
    ((SavedFR.U[I.N] and $7FFFFFFF) >= $00800000) and not IsNaNBits(SavedFR.U[I.N]) then
    Events := Events or EventV;
  if (K = oDSQRT) and ((SavedFR.Q[I.N shr 1] and $8000000000000000) <> 0) and
    ((SavedFR.Q[I.N shr 1] and $7FFFFFFFFFFFFFFF) >= $0010000000000000) and not IsNaN64(SavedFR.Q[I.N shr 1]) then
    Events := Events or EventV;
  if Compare then
  begin
    Events := Events and EventV;
    if AnyNaN and (K in [oFCMPGT, oDCMPGT]) then
      Events := EventV;
  end;
  if ToInteger then
  begin
    Events := 0; // FTRC does not signal inexact or denormal-input error.
    if AnyNaN then
      Events := EventV
    else if DoubleInput then
    begin
      if (SavedFR.D[I.N shr 1] >= 2147483648.0) or
        (SavedFR.D[I.N shr 1] < -2147483648.0) then
        Events := EventV;
    end
    else if (SavedFR.S[I.N] >= 2147483648.0) or
      (SavedFR.S[I.N] < -2147483648.0) then
      Events := EventV;
  end;

  var ResultFR := S.FR;
  var ResultFPUL := S.FPUL;
  var ResultT := S.T;
  if not Compare and not ToInteger then
    if K = oFCNVDS then
      OutputSingle(ResultFPUL, Events)
    else if DoubleOutput then
      OutputDouble(ResultFR.Q[I.N shr 1], Events)
    else
      for var J := 0 to 15 do
        if (OutputMask and (Cardinal(1) shl J)) <> 0 then
          OutputSingle(ResultFR.U[J], Events);

  // Special conditions have priority over normal rounding conditions.
  if (Events and EventV) <> 0 then
    Events := EventV
  else if (Events and EventZ) <> 0 then
    Events := EventZ
  else if not DN and AnyDenormal and not AnyNaN and
    not (K in [oFTRC, oDFTRC]) then
    Events := EventE;
  S.FR := SavedFR;
  S.FPUL := SavedFPUL;
  S.T := SavedT;
  S.FPSCR := (OldFPSCR and not Cardinal($3F000)) or (Events shl 12) or ((Events and 31) shl 2);

  var Potential: Cardinal := 0;
  case K of
    oFADD, oFSUB, oFMUL, oFDIV, oFMAC, oDADD, oDSUB, oDMUL, oDDIV, oFCNVDS:
      Potential := 7;
    oFSQRT, oDSQRT, oFLOAT:
      Potential := EventI;
  end;
  Result := ((Events and EventE) <> 0) or
    (((Events and 31) and (OldFPSCR shr 7)) <> 0) or
    ((Potential and (OldFPSCR shr 7)) <> 0);
  if Result then
  begin
    S.EXPEVT := SH4ExcFPU;
    FExcepted := True;
    Exit;
  end;
  if Compare then
    S.T := ResultT
  else if ToFPUL then
    S.FPUL := ResultFPUL
  else if DoubleOutput then
    S.FR.Q[I.N shr 1] := ResultFR.Q[I.N shr 1]
  else
    for var J := 0 to 15 do
      if (OutputMask and (Cardinal(1) shl J)) <> 0 then
        S.FR.U[J] := ResultFR.U[J];
end;

function TSH4.OpFABS(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.U[N] := S.FR.U[N] and $7FFFFFFF;
end;

function TSH4.OpFNEG(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.U[N] := S.FR.U[N] xor $80000000;
end;

// FADD, FSUB, FMUL and FDIV in single precision; with FPSCR.DN denormal
// operands and results are flushed to zero.
function TSH4.OpFADD(I: PSH4Inst): Boolean;
begin
  Result := False;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if (S.FPSCR and FPSCRDN) = 0 then
    S.FR.S[I.N] := BitsSingle(X) + BitsSingle(Y)
  else
    S.FR.U[I.N] := FlushBits(SingleBits(BitsSingle(FlushBits(X)) + BitsSingle(FlushBits(Y))));
end;

function TSH4.OpFSUB(I: PSH4Inst): Boolean;
begin
  Result := False;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if (S.FPSCR and FPSCRDN) = 0 then
    S.FR.S[I.N] := BitsSingle(X) - BitsSingle(Y)
  else
    S.FR.U[I.N] := FlushBits(SingleBits(BitsSingle(FlushBits(X)) - BitsSingle(FlushBits(Y))));
end;

function TSH4.OpFMUL(I: PSH4Inst): Boolean;
begin
  Result := False;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if (S.FPSCR and FPSCRDN) = 0 then
    S.FR.S[I.N] := BitsSingle(X) * BitsSingle(Y)
  else
    S.FR.U[I.N] := FlushBits(SingleBits(BitsSingle(FlushBits(X)) * BitsSingle(FlushBits(Y))));
end;

function TSH4.OpFDIV(I: PSH4Inst): Boolean;
begin
  Result := False;
  var X := S.FR.U[I.N];
  var Y := S.FR.U[I.M];
  if (S.FPSCR and FPSCRDN) = 0 then
    S.FR.S[I.N] := BitsSingle(X) / BitsSingle(Y)
  else
    S.FR.U[I.N] := FlushBits(SingleBits(BitsSingle(FlushBits(X)) / BitsSingle(FlushBits(Y))));
end;

function TSH4.OpFMAC(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  F: Single;
  DV: Double;
  DN: Boolean;
begin
  Result := False;
  N := I.N;
  M := I.M;
  DN := (S.FPSCR and FPSCRDN) <> 0;
  var X := S.FR.S[1];
  var Y := S.FR.S[M];
  var Z := S.FR.S[N];
  if DN then
  begin
    X := FlushSingle(X);
    Y := FlushSingle(Y);
    Z := FlushSingle(Z);
  end;
  DV := Double(X) * Double(Y) + Double(Z);
  F := RoundToSingle(DV);
  if DN then
    F := FlushSingle(F);
  S.FR.S[N] := F;
end;

function TSH4.OpFSQRT(I: PSH4Inst): Boolean;
var
  N: Integer;
  F: Single;
  DN: Boolean;
begin
  Result := False;
  N := I.N;
  DN := (S.FPSCR and FPSCRDN) <> 0;
  F := S.FR.S[N];
  if DN then
    F := FlushSingle(F);
  F := RoundToSingle(Sqrt(Double(F)));
  S.FR.S[N] := F;
end;

function TSH4.OpFSRRA(I: PSH4Inst): Boolean;
begin
  Result := SH4FSRRA(S.FR.U[I.N], S.FPSCR);
  if Result then
  begin
    S.EXPEVT := SH4ExcFPU;
    FExcepted := True;
  end;
end;

function TSH4.OpFCMPEQ(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  if IsNaNBits(S.FR.U[N]) or IsNaNBits(S.FR.U[M]) then
    S.T := 0
  else
    S.T := Cardinal(Ord(S.FR.S[N] = S.FR.S[M]));
end;

function TSH4.OpFCMPGT(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  if IsNaNBits(S.FR.U[N]) or IsNaNBits(S.FR.U[M]) then
    S.T := 0
  else
    S.T := Cardinal(Ord(S.FR.S[N] > S.FR.S[M]));
end;

function TSH4.OpFLOAT(I: PSH4Inst): Boolean;
var
  N: Integer;
  F: Single;
begin
  Result := False;
  N := I.N;
  F := Integer(S.FPUL);
  S.FR.S[N] := F;
end;

function TSH4.OpFTRC(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FPUL := SingleToInt(S.FR.S[N]);
end;

// FVm, FVn and XMTRX straight from the banks, as stored (FR(n + 3) is stored
// at n + 2).
function TSH4.OpFIPR(I: PSH4Inst): Boolean;
begin
  var Bounds := FDotBounds;
  if not FastVectors then
    Bounds := nil;
  Result := SH4FIPRBanks(PSH4Vector(@S.FR.U[I.M])^, PSH4Vector(@S.FR.U[I.N])^, S.FPSCR, S.FR.U[I.N + 2], Bounds);
  if Result then
  begin
    S.EXPEVT := SH4ExcFPU;
    FExcepted := True;
  end;
end;

function TSH4.OpFTRV(I: PSH4Inst): Boolean;
begin
  var Bounds := FTransformBounds;
  if not FastVectors then
    Bounds := nil;
  Result := SH4FTRVBanks(PSH4Matrix(@S.XF.U[0])^, PSH4Vector(@S.FR.U[I.N])^, S.FPSCR, Bounds);
  if Result then
  begin
    S.EXPEVT := SH4ExcFPU;
    FExcepted := True;
  end;
end;

function TSH4.OpFSCA(I: PSH4Inst): Boolean;
begin
  // Cache the hardware result by the phase and the rounding mode.
  // A sine/cosine pair can never be all zero.
  if FFastArcadeJIT and ((S.FPSCR and (FPSCRPR or $F80)) = 0) then
  begin
    if FTrigPairs = nil then
      SetLength(FTrigPairs, $20000);
    var Key := (S.FPUL and $FFFF) or (Cardinal(Ord((S.FPSCR and 3) = 1)) shl 16);
    var Pair := FTrigPairs[Key];
    if Pair <> 0 then
    begin
      S.FR.Q[I.N shr 1] := Pair;
      S.FPSCR := (S.FPSCR and not Cardinal($3F000)) or $1004;
      Exit(False);
    end;
    Result := SH4FSCA(S.FPUL, S.FPSCR, S.FR.U[I.N + 1], S.FR.U[I.N]);
    FTrigPairs[Key] := S.FR.Q[I.N shr 1];
    Exit;
  end;
  Result := SH4FSCA(S.FPUL, S.FPSCR, S.FR.U[I.N + 1], S.FR.U[I.N]);
  if Result then
  begin
    S.EXPEVT := SH4ExcFPU;
    FExcepted := True;
  end;
end;

function TSH4.OpFSCHG(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.FPSCR := S.FPSCR xor FPSCRSZ;
end;

function TSH4.OpFRCHG(I: PSH4Inst): Boolean;
begin
  Result := False;
  S.FPSCR := S.FPSCR xor FPSCRFR;
  SwapFPBanks;
end;

function TSH4.OpDABS(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.Q[N shr 1] := S.FR.Q[N shr 1] and $7FFFFFFFFFFFFFFF;
end;

function TSH4.OpDNEG(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.Q[N shr 1] := S.FR.Q[N shr 1] xor $8000000000000000;
end;

function TSH4.OpDADD(I: PSH4Inst): Boolean;
var
  N, M: Integer;
  DV: Double;
  DN: Boolean;
begin
  Result := False;
  N := I.N;
  M := I.M;
  DN := (S.FPSCR and FPSCRDN) <> 0;
  var X := S.FR.D[N shr 1];
  var Y := S.FR.D[M shr 1];
  if DN then
  begin
    X := FlushDouble(X);
    Y := FlushDouble(Y);
  end;
  case TOp(I.Kind) of
    oDADD:
      DV := X + Y;
    oDSUB:
      DV := X - Y;
    oDMUL:
      DV := X * Y;
  else
    DV := X / Y;
  end;
  if DN then
    DV := FlushDouble(DV);
  S.FR.D[N shr 1] := DV;
end;

function TSH4.OpDSQRT(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.D[N shr 1] := Sqrt(S.FR.D[N shr 1]);
end;

function TSH4.OpDCMPEQ(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  if IsNaN64(S.FR.Q[N shr 1]) or IsNaN64(S.FR.Q[M shr 1]) then
    S.T := 0
  else
    S.T := Cardinal(Ord(S.FR.D[N shr 1] = S.FR.D[M shr 1]));
end;

function TSH4.OpDCMPGT(I: PSH4Inst): Boolean;
var
  N, M: Integer;
begin
  Result := False;
  N := I.N;
  M := I.M;
  if IsNaN64(S.FR.Q[N shr 1]) or IsNaN64(S.FR.Q[M shr 1]) then
    S.T := 0
  else
    S.T := Cardinal(Ord(S.FR.D[N shr 1] > S.FR.D[M shr 1]));
end;

function TSH4.OpDFLOAT(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.D[N shr 1] := Integer(S.FPUL);
end;

function TSH4.OpDFTRC(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FPUL := DoubleToInt(S.FR.D[N shr 1]);
end;

function TSH4.OpFCNVSD(I: PSH4Inst): Boolean;
var
  N: Integer;
begin
  Result := False;
  N := I.N;
  S.FR.D[N shr 1] := BitsSingle(S.FPUL);
end;

function TSH4.OpFCNVDS(I: PSH4Inst): Boolean;
var
  N: Integer;
  F: Single;
  DN: Boolean;
begin
  Result := False;
  N := I.N;
  DN := (S.FPSCR and FPSCRDN) <> 0;
  F := RoundToSingle(S.FR.D[N shr 1]);
  if DN then
    F := FlushSingle(F);
  S.FPUL := SingleBits(F);
end;

function TSH4.OpIllegal(I: PSH4Inst): Boolean;
begin
  if (TOp(I.Kind) = oIllegal) and Assigned(FIllegalHook) then
  begin
    S.PC := I.Addr;
    Inc(FSideEffects);
    if FIllegalHook(FIllegalUser, I.Addr) then
    begin
      FJumped := True;
      FJumpTarget := S.PC;
      FStop := StopLeave;
      Exit(True);
    end;
  end;
  case TOp(I.Kind) of
    oIllegal:
      S.EXPEVT := SH4ExcIllegal;
    oSlotIllegal:
      S.EXPEVT := SH4ExcSlotIllegal;
    oFPUDisabled:
      S.EXPEVT := SH4ExcFPUDisabled;
  else
    S.EXPEVT := SH4ExcSlotFPUDisabled;
  end;
  FExcepted := True;
  Exit(True);
end;

function TSH4.Execute(Insts: PSH4Inst; Count: Integer; out Next: Cardinal): Integer;
var
  I: PSH4Inst;
begin
  Result := 0;
  FJumped := False;
  FExcepted := False;
  I := Insts;
  while Result < Count do
  begin
    if SH4Ops[TOp(I.Kind)](Self, I) then
    begin
      // A fault or exception stops before the instruction; TRAPA and an
      // accepted illegal-instruction hook complete it and leave the block.
      if FStop = StopTrap then
      begin
        FStop := StopNone;
        Inc(Result);
        Next := S.PC;
        Exit;
      end;
      if FStop = StopLeave then
      begin
        FStop := StopNone;
        Inc(Result);
        Inc(I);
      end;
      Break;
    end;
    Inc(Result);
    Inc(I);
  end;

  if FFault or FExcepted then
  begin
    FFault := False;
    Fault(S.EXPEVT, I^, (I.Flags and IFSlot) <> 0);
    Next := S.PC;
    Exit;
  end;

  Dec(I);
  if FJumped then
    Next := FJumpTarget
  else if (I.Flags and IFDelayed) <> 0 then
    Next := I.Addr + 2
  else if S.DelaySlot then
  begin
    Next := S.DelayTarget;
    S.DelaySlot := False;
    if S.RTEPending then
    begin
      S.RTEPending := False;
      SetSRValue(S.RTESR);
    end;
  end
  else if TOp(I.Kind) in [oROTDIV, oDIVROT] then
    // A fused run of division steps ends the block (at a page boundary).
    Next := I.Addr + (I.Imm and $FFFF) * 4
  else
    Next := I.Addr + 2;
end;

{ Blocks }

procedure TSH4.ClearBlocks;
begin
  JitDrop;
  FillChar(FBlockHead, SizeOf(FBlockHead), 0);
  FBlockCount := 0;
  FInstChunk := 0;
  FInstUsed := 0;
  FCodeChunk := 0;
  FCodeUsed := 0;
end;

procedure TSH4.InvalidateBlocks;
begin
  ClearBlocks;
end;

function TSH4.FetchWord(Address: Cardinal; out Op: Word): Boolean;
begin
  if Assigned(FFetch) then
  begin
    if ((Address and 1) <> 0) and not FLenient then
    begin
      S.TEA := Address;
      S.EXPEVT := SH4ExcAddressRead;
      Exit(False);
    end;
    Op := FFetch(FFetchUser, Address);
    Exit(True);
  end;
  var P := FReadMap[Address shr 16];
  if (P <> nil) and ((Address and 1) = 0) then
  begin
    Op := PWord(P + (Address and $FFFF))^;
    Exit(True);
  end;
  Op := Word(SlowRead(Address, 2));
  Result := not FFault;
  FFault := False;
end;

function TSH4.BlockValid(B: PSH4Block): Boolean;
begin
  if (B.GenPtr^ = B.Gen) and (B.GenPtr2^ = B.Gen2) then
    Exit(True);
  // Compare contiguous instruction bytes in bulk. A translated block
  // stays within its physical 4 KiB page. A direct block may straddle
  // two independently mapped 64 KiB regions.
  var Bytes := Integer(B.Words) * 2;
  if B.Translated then
  begin
    var P := FBus.ReadPages[B.Phys shr 16];
    if (P = nil) or not CompareMem(P + (B.Phys and $FFFF), B.Code, Bytes) then
      Exit(False);
  end
  else
  begin
    var Address := B.PC;
    var Code := PByte(B.Code);
    while Bytes > 0 do
    begin
      var P := FReadMap[Address shr 16];
      var Size := $10000 - Integer(Address and $FFFF);
      if Size > Bytes then
        Size := Bytes;
      if (P = nil) or not CompareMem(P + (Address and $FFFF), Code, Size) then
        Exit(False);
      Inc(Code, Size);
      Dec(Bytes, Size);
      if Bytes > 0 then
        Inc(Address, Cardinal(Size));
    end;
  end;
  B.Gen := B.GenPtr^;
  B.Gen2 := B.GenPtr2^;
  Result := True;
end;

function TSH4.BlockMapped(B: PSH4Block): Boolean;
begin
  // Translated code is reused while its virtual address still maps to the
  // physical address it was read from. Code whose page is not mapped now
  // (the fetch takes a TLB miss) is kept for when it is again.
  FMapStale := False;
  if not B.Translated or (B.Epoch = FTLBEpoch) then
    Exit(True);
  Result := False;
  FMapStale := True;
  if (S.MMUCR and 1) = 0 then
    Exit;
  FMapStale := False;
  var Page := TLBPage(B.PC);
  var Phys: Cardinal;
  if (Page <> nil) and (Page.Read <> nil) then
    Phys := Page.Phys or (B.PC and $FFF)
  else
  begin
    if not Translate(B.PC, False, Phys) then
    begin
      FFault := False;
      Exit;
    end;
    TLBFill(B.PC, Phys, False);
  end;
  FMapStale := Phys <> B.Phys;
  if FMapStale then
    Exit;
  B.Epoch := FTLBEpoch;
  Result := True;
end;

function TSH4.FindBlock(PC, AMode: Cardinal): PSH4Block;
begin
  Result := FBlockHead[(PC shr 1) and (BlockBuckets - 1)];
  while Result <> nil do
  begin
    if (Result.PC = PC) and (Result.Mode = AMode) then
    begin
      FMapStale := True;
      if not Result.Translated or BlockMapped(Result) then
      begin
        if BlockValid(Result) then
          Exit;
        FMapStale := True;
      end;
      // Stale code: unlink by marking an impossible mode; rebuilt below.
      if FMapStale then
        Result.Mode := $FFFFFFFF;
      Exit(nil);
    end;
    Result := Result.Next;
  end;
end;

function TSH4.BuildBlock(PC, AMode: Cardinal): PSH4Block;
begin
  Result := nil;
  if (PC and 1) <> 0 then
    Exit;
  // Only code in host memory is cached; device memory runs by steps. With
  // address translation, a block of P0/P3 code stays within one 4 KiB page
  // mapped by an entry of at least that size.
  var Translated := False;
  var CodePage: PByte := nil;
  var Phys: Cardinal := 0;
  if FReadMap[PC shr 16] = nil then
  begin
    if ((S.MMUCR and 1) = 0) or (TLBIndex(PC) < 0) then
      Exit;
    var Page := TLBPage(PC);
    if (Page = nil) or (Page.Read = nil) then
    begin
      var Target: Cardinal;
      if not Translate(PC, False, Target) then
      begin
        // The fetch faults when it runs by steps.
        FFault := False;
        Exit;
      end;
      TLBFill(PC, Target, False);
      Page := TLBPage(PC);
      if (Page = nil) or (Page.Read = nil) then
        Exit;
    end;
    Translated := True;
    CodePage := Page.Read;
    Phys := Page.Phys or (PC and $FFF);
  end;
  if FInstUsed + MaxBlockInsts + 1 > InstChunkSize then
  begin
    Inc(FInstChunk);
    FInstUsed := 0;
  end;
  if FCodeUsed + MaxBlockInsts + 1 > InstChunkSize then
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
  var B: PSH4Block := @FBlockChunks[Chunk][FBlockCount mod BlockChunkSize];
  var Insts: PSH4Inst := @FInstChunks[FInstChunk][FInstUsed];
  var Code: PWord := @FCodeChunks[FCodeChunk][FCodeUsed];
  var Count := 0;
  var Address := PC;
  var Slot := False;
  while Count < MaxBlockInsts + 1 do
  begin
    var Op: Word;
    if Translated then
    begin
      if ((Address xor PC) and $FFFFF000) <> 0 then
        Break;
      Op := PWord(CodePage + (Address and $FFF))^;
    end
    else
    begin
      var Page := FReadMap[Address shr 16];
      if Page = nil then
        Break;
      Op := PWord(Page + (Address and $FFFF))^;
    end;
    var delayed := Decode(Op, Address, AMode, Slot, Insts[Count]);
    Code[Count] := Op;
    Inc(Count);
    Inc(Address, 2);
    if Slot or ((Insts[Count - 1].Flags and IFEnd) <> 0) then
      Break;
    Slot := delayed;
    if Slot then
      Continue;
    if (Count >= MaxBlockInsts) or ((Address and $FFF) = 0) then
      Break;
  end;
  // A delayed branch whose slot could not be fetched runs by steps.
  if (Count > 0) and ((Insts[Count - 1].Flags and IFDelayed) <> 0) then
    Dec(Count);
  if Count = 0 then
    Exit;
  Inc(FBlockCount);
  Inc(FInstUsed, Count);
  Inc(FCodeUsed, Count);
  Inc(FBlocksBuilt);
  var Ops := Count;
  FuseBlock(Insts, Ops);
  B.PC := PC;
  B.Mode := AMode;
  B.Count := Ops;
  B.Words := Count;
  B.Insts := Insts;
  B.Code := Code;
  B.Translated := Translated;
  B.Phys := Phys;
  B.Epoch := FTLBEpoch;
  if Translated then
  begin
    var G := FBus.Gens[Phys shr 16];
    if G <> nil then
      B.GenPtr := @G[(Phys shr 12) and 15]
    else
      B.GenPtr := @FZeroGens[0];
    B.GenPtr2 := B.GenPtr;
  end
  else
  begin
    B.GenPtr := @FGenMap[PC shr 16][(PC shr 12) and 15];
    var Last := PC + Cardinal(Count - 1) * 2;
    B.GenPtr2 := @FGenMap[Last shr 16][(Last shr 12) and 15];
  end;
  B.Gen := B.GenPtr^;
  B.Gen2 := B.GenPtr2^;
  B.Idle := False;
  B.NestedHits := 0;
  B.Link[0] := nil;
  B.Link[1] := nil;
  B.Runs := 0;
  B.Native := nil;
  var Bucket := (PC shr 1) and (BlockBuckets - 1);
  B.Next := FBlockHead[Bucket];
  FBlockHead[Bucket] := B;
  Result := B;
end;

{ Control }

constructor TSH4.Create(const Bus: TSH4Bus; NowCounter, DeadlineCounter: PInt64; AllowZeroSlot: Boolean);
begin
  inherited Create;
  if (Bus.ReadPages = nil) or (Bus.WritePages = nil) or (Bus.Gens = nil) or
    not Assigned(Bus.Read) or not Assigned(Bus.Write) or not Assigned(Bus.Burst) then
    raise EArgumentException.Create('SH-4 requires complete bus tables and callbacks');
  if (NowCounter = nil) or (DeadlineCounter = nil) then
    raise EArgumentException.Create('SH-4 requires time counters');
  FBus := Bus;
  FAllowZeroSlot := AllowZeroSlot;
  Now := NowCounter;
  Deadline := DeadlineCounter;
  FBlocksEnabled := True;
  IdleSkipping := True;
  FastVectors := True;
  FJitHot := JitHot;
  if FJitHot <= 0 then
    FJitHot := 16;
  Reset;
end;

destructor TSH4.Destroy;
begin
  {$IF Defined(CPUARM64) and Defined(ANDROID)}
  FVectorJit.Free;
  {$ENDIF}
  FJit.Free;
  inherited;
end;

procedure TSH4.SetStepHook(Hook: TSH4StepHook; User: Pointer);
begin
  FStepHook := Hook;
  FStepUser := User;
  ClearBlocks;
end;

procedure TSH4.SetFetchHook(Fetch: TSH4Fetch; User: Pointer);
begin
  FFetch := Fetch;
  FFetchUser := User;
  ClearBlocks;
end;

procedure TSH4.SetIllegalHook(Hook: TSH4IllegalHook; User: Pointer);
begin
  FIllegalHook := Hook;
  FIllegalUser := User;
end;

procedure TSH4.Reset;
begin
  S := Default(TSH4State);
  S.PC := $A0000000;
  S.SR := $700000F0;
  S.T := 0;
  S.FPSCR := $00040001;
  FIRQLevel := 0;
  FIRQCode := 0;
  FFault := False;
  FExitRequest := False;
  BuildMaps;
  ClearBlocks;
  UpdateUTLBKeys;
  TLBFlush;
end;

procedure TSH4.SetInterrupt(Level: Integer; Code: Cardinal);
begin
  FIRQLevel := Level;
  FIRQCode := Code;
  if Level > Integer((S.SR shr 4) and 15) then
    FExitRequest := True;
end;

procedure TSH4.RequestExit;
begin
  FExitRequest := True;
end;

procedure TSH4.Run;
begin
{$IFDEF CPUX64}
  var SavedMXCSR := ReadHostMXCSR;
  // Guest DN is handled explicitly. Host DAZ/FTZ must not change either
  // the arithmetic result or the exception flags observed by the wrapper.
  WriteHostMXCSR(SavedMXCSR and not Cardinal($8040));
{$ENDIF}
  FHostMaskSaved := GetExceptionMask;
  FHostRoundSaved := GetRoundMode;
  SetExceptionMask(exAllArithmeticExceptions);
  ApplyHostRounding;
  try
    RunBlocks;
  finally
    ClearExceptions(False);
    SetExceptionMask(FHostMaskSaved);
    SetRoundMode(FHostRoundSaved);
{$IFDEF CPUX64}
    WriteHostMXCSR(SavedMXCSR and not Cardinal($3F));
{$ENDIF}
  end;
end;

{ Wait loops }

// Programs wait for an interrupt-driven change by polling memory, often with
// a timeout counter. Such a loop is recognised by observing two iterations:
// no device access, exception or system call; every store writes back the
// value already in memory except a single word that drops by one (the
// timeout); registers come back unchanged but for copies of that word; and
// both iterations take the same time. Until the next scheduler event nothing
// else can change what the loop reads, so further iterations would repeat
// exactly: the clock, the counter and its copies advance by whole iterations
// at once, stopping short of any value the loop could compare the counter
// with. The result equals running the iterations.

procedure TSH4.JournalWrite(A: Cardinal; Size: Integer);
begin
  // Direct-mapped memory: system RAM through P0 (untranslated), P1 or P2.
  var P := FReadMap[A shr 16];
  if P = nil then
  begin
    FJournalFull := True;
    Exit;
  end;
  var Phys := A and $1FFFFFFF;
  if not ((A shr 29) in [0, 4, 5]) then
    Phys := $FFFFFFFF;
  JournalHost(A, P + (A and $FFFF), @FGenMap[A shr 16][(A shr 12) and 15], Phys, Size);
end;

procedure TSH4.JournalHost(A: Cardinal; Host: PByte; Gen: PCardinal; Phys: Cardinal; Size: Integer);
begin
  for var K := 0 to FJournalCount - 1 do
    if FJournal[K].Host = Host then
    begin
      if FJournal[K].Size <> Size then
        FJournalFull := True;
      Exit;
    end;
  if FJournalCount > High(FJournal) then
  begin
    FJournalFull := True;
    Exit;
  end;
  var Old: UInt64;
  case Size of
    1:
      Old := Host^;
    2:
      Old := PWord(Host)^;
    4:
      Old := PCardinal(Host)^;
  else
    Old := PUInt64(Host)^;
  end;
  FJournal[FJournalCount].Address := A;
  FJournal[FJournalCount].Size := Size;
  FJournal[FJournalCount].Old := Old;
  FJournal[FJournalCount].Host := Host;
  FJournal[FJournalCount].Gen := Gen;
  FJournal[FJournalCount].Phys := Phys;
  Inc(FJournalCount);
end;

function TSH4.IdleIteration(out Counter: Cardinal; out Delta: Int64): Boolean;
begin
  Result := False;
  Counter := 0;
  Delta := 0;
  var Cycles := Now^ - FIdleNow0;
  if FIdleReadOnly and (FJournalCount <> 0) then
    Exit;
  if (FSideEffects <> FIdleSide0) or FJournalFull or (Cycles <= 0) or (Cycles > 512) or S.DelaySlot then
    Exit;
  var OldValue, NewValue: Cardinal;
  OldValue := 0;
  NewValue := 0;
  for var K := 0 to FJournalCount - 1 do
  begin
    var A := FJournal[K].Address;
    // System RAM only.
    if (FJournal[K].Phys < $0C000000) or (FJournal[K].Phys >= $10000000) then
      Exit;
    var P := FJournal[K].Host;
    var Current: UInt64;
    case FJournal[K].Size of
      1:
        Current := P^;
      2:
        Current := PWord(P)^;
      4:
        Current := PCardinal(P)^;
    else
      Current := PUInt64(P)^;
    end;
    if Current = FJournal[K].Old then
      Continue;
    if (FJournal[K].Size <> 4) or (Counter <> 0) or (Cardinal(Current) <> Cardinal(FJournal[K].Old) - 1) then
      Exit;
    Counter := A;
    FIdleCounterHost := P;
    FIdleCounterGen := FJournal[K].Gen;
    OldValue := Cardinal(FJournal[K].Old);
    NewValue := Cardinal(Current);
    Delta := -1;
  end;
  for var I := 0 to 15 do
    if (S.R[I] <> FIdleStart.R[I]) and not ((Counter <> 0) and (FIdleStart.R[I] = OldValue) and (S.R[I] = NewValue)) then
      Exit;
  // The TLB arrays change through P4 writes (side effects) or LDTLB, which
  // moves the translation epoch; the operand-cache RAM through the bus path.
  Result := (FTLBEpoch = FIdleEpoch) and
    CompareMem(@S.RBank, @FIdleStart.RBank, NativeUInt(@S.UTLB) - NativeUInt(@S.RBank));
end;

procedure TSH4.KeepIdleStart;
begin
  // The state up to the TLB arrays (see IdleIteration).
  Move(S, FIdleStart, NativeUInt(@S.UTLB) - NativeUInt(@S));
  FIdleEpoch := FTLBEpoch;
end;

procedure TSH4.IdleCheck;
begin
  if Now^ = FIdleNow0 then
    Exit;
  var Counter: Cardinal;
  var Delta: Int64;
  if not IdleIteration(Counter, Delta) or ((FIdlePhase = 2) and
    ((Now^ - FIdleNow0 <> FIdleCycles) or (Counter <> FIdleCounter))) then
  begin
    FIdleRejected := FIdleHead;
    if FIdleSkipped = FIdleHead then
      FIdleSkipped := 0;
    FIdlePhase := 0;
    FIdleHits := 0;
    FJournalOn := False;
    Exit;
  end;
  if FIdlePhase = 1 then
  begin
    // A second iteration must repeat the first.
    FIdlePhase := 2;
    FIdleCycles := Now^ - FIdleNow0;
    FIdleCounter := Counter;
    KeepIdleStart;
    FIdleNow0 := Now^;
    FIdleSide0 := FSideEffects;
    FJournalCount := 0;
    FJournalFull := False;
    Exit;
  end;
  FIdlePhase := 0;
  FIdleHits := 0;
  FJournalOn := False;
  // Whole iterations up to the next event, leaving the last ones to run.
  var Iterations := (Deadline^ - Now^) div FIdleCycles - 1;
  var Copies: Cardinal := 0;
  var Value: Cardinal := 0;
  if Counter <> 0 then
  begin
    Value := PCardinal(FIdleCounterHost)^;
    for var I := 0 to 15 do
      if (S.R[I] = Value) and (FIdleStart.R[I] = Value + 1) then
        Copies := Copies or (Cardinal(1) shl I);
    // Stop before the counter reaches 1, or any value a register holds.
    if Value < 3 then
      Exit;
    Iterations := Min(Iterations, Int64(Value) - 2);
    for var I := 0 to 15 do
      if ((Copies shr I) and 1 = 0) and (S.R[I] < Value) and (Int64(Value) - S.R[I] <= Iterations) then
        Iterations := Int64(Value) - S.R[I] - 1;
    for var I := 0 to 7 do
      if (S.RBank[I] < Value) and (Int64(Value) - S.RBank[I] <= Iterations) then
        Iterations := Int64(Value) - S.RBank[I] - 1;
  end;
  if Iterations <= 0 then
    Exit;
  FIdleSkipped := FIdleHead;
  Inc(Now^, Iterations * FIdleCycles);
  Inc(InstructionsExecuted, Iterations * FIdleCycles);
  Inc(IdleCyclesSkipped, Iterations * FIdleCycles);
  if Counter <> 0 then
  begin
    var NewValue := Value - Cardinal(Iterations);
    PCardinal(FIdleCounterHost)^ := NewValue;
    Inc(FIdleCounterGen^, Cardinal(Iterations));
    for var I := 0 to 15 do
      if (Copies shr I) and 1 <> 0 then
        S.R[I] := NewValue;
  end;
end;

procedure TSH4.RunBlocks;
var
  Prev, B: PSH4Block;
  Next: Cardinal;
  Count: Integer;
begin
  // Kept apart from Run's exception frame so its variables stay in registers.
  FExitRequest := False;
  Prev := nil;
  // A probe never spans scheduler events (they may change memory).
  FIdlePhase := 0;
  FIdleHits := 0;
  FJournalOn := False;
  while Now^ < Deadline^ do
  begin
    if (FIdlePhase <> 0) and ((S.PC = FIdleHead) or (Now^ - FIdleNow0 > 512)) then
      IdleCheck;
    if (FIRQLevel > Integer((S.SR shr 4) and 15)) and ((S.SR and SRBL) = 0) and not S.DelaySlot then
    begin
      S.INTEVT := FIRQCode;
      if S.Sleeping then
        S.PC := S.PC + 2;
      EnterException(0, $600, S.PC);
      Inc(Now^);
    end;
    if S.Sleeping then
    begin
      Now^ := Deadline^;
      Break;
    end;
    B := nil;
    if FBlocksEnabled and not S.DelaySlot and not Assigned(FFetch) and not Assigned(FStepHook) then
    begin
      var AMode := Mode;
      // The previous block remembers its last two successors.
      if Prev <> nil then
      begin
        B := Prev.Link[0];
        if (B = nil) or (B.PC <> S.PC) or (B.Mode <> AMode) then
        begin
          B := Prev.Link[1];
          if (B <> nil) and ((B.PC <> S.PC) or (B.Mode <> AMode)) then
            B := nil;
        end;
        if (B <> nil) and ((B.GenPtr^ <> B.Gen) or (B.GenPtr2^ <> B.Gen2)) and not BlockValid(B) then
          B := nil;
        if (B <> nil) and B.Translated and (B.Epoch <> FTLBEpoch) and not BlockMapped(B) then
          B := nil;
      end;
      if B = nil then
      begin
        B := FindBlock(S.PC, AMode);
        if B = nil then
          B := BuildBlock(S.PC, AMode);
        if (Prev <> nil) and (B <> nil) then
        begin
          Prev.Link[1] := Prev.Link[0];
          Prev.Link[0] := B;
        end;
      end;
    end;
    if B <> nil then
    begin
      if not FUseJit or not JitReady(B) then
        Count := Execute(B.Insts, B.Count, Next) + FFusedExtra
      else
      begin
        // B's code, and the blocks it went on into: all done after the last
        // one, or as Execute for it.
        Count := JitRun(B, Next);
        if Count < 0 then
        begin
          Prev := B;
          if FExitRequest then
          begin
            FExitRequest := False;
            Break;
          end;
          Continue;
        end;
      end;
      FFusedExtra := 0;
      S.PC := Next;
      Inc(InstructionsExecuted, Count);
      if Count = 0 then
        Count := 1;
      Inc(Now^, Count);
      // A short backward branch closes a loop; one entered often enough is
      // probed as a possible wait loop.
      var Last := B.PC + Cardinal(B.Words) * 2;
      if (Next < Last) and (Last - Next <= IdleReach) and (FIdlePhase = 0) then
      begin
        if Next <> FIdleHead then
        begin
          FIdleHead := Next;
          FIdleHits := 0;
        end
        else
        begin
          Inc(FIdleHits);
          if ((FIdleHits >= 16) or (Next = FIdleSkipped)) and IdleSkipping and (Next <> FIdleRejected) and
            not S.DelaySlot then
          begin
            FIdlePhase := 1;
            FIdleReadOnly := Last - Next > IdleNear;
            KeepIdleStart;
            FIdleNow0 := Now^;
            FIdleSide0 := FSideEffects;
            FJournalCount := 0;
            FJournalFull := False;
            FJournalOn := True;
          end;
        end;
      end;
    end
    else
      StepInstruction;
    Prev := B;
    if FExitRequest then
    begin
      FExitRequest := False;
      Break;
    end;
  end;
end;

procedure TSH4.Step;
begin
{$IFDEF CPUX64}
  var SavedMXCSR := ReadHostMXCSR;
  WriteHostMXCSR(SavedMXCSR and not Cardinal($8040));
{$ENDIF}
  var SavedMask := GetExceptionMask;
  var SavedRound := GetRoundMode;
  SetExceptionMask(exAllArithmeticExceptions);
  ApplyHostRounding;
  try
    StepInstruction;
  finally
    ClearExceptions(False);
    SetExceptionMask(SavedMask);
    SetRoundMode(SavedRound);
{$IFDEF CPUX64}
    WriteHostMXCSR(SavedMXCSR and not Cardinal($3F));
{$ENDIF}
  end;
end;

procedure TSH4.StepInstruction;
begin
  Inc(FSideEffects);
  if (FIRQLevel > Integer((S.SR shr 4) and 15)) and ((S.SR and SRBL) = 0) and not S.DelaySlot then
  begin
    S.INTEVT := FIRQCode;
    if S.Sleeping then
      S.PC := S.PC + 2;
    EnterException(0, $600, S.PC);
  end;
  Inc(Now^);
  if S.Sleeping then
    Exit;
  if Assigned(FStepHook) then
    FStepHook(FStepUser, S.PC);
  var Op: Word;
  var Slot := S.DelaySlot;
  if not FetchWord(S.PC, Op) then
  begin
    FScratch[0].Addr := S.PC;
    FScratch[0].Flags := 0;
    if Slot then
      FScratch[0].Flags := IFSlot;
    Fault(S.EXPEVT, FScratch[0], Slot);
    Exit;
  end;
  Decode(Op, S.PC, Mode, Slot, FScratch[0]);
  var Next: Cardinal;
  var Count := Execute(@FScratch[0], 1, Next);
  S.PC := Next;
  Inc(InstructionsExecuted, Count);
end;

{ Recompiler }

// A block as generated code, written in HW.JIT's operations: it calls its
// instructions' handlers (SH4Ops) one after another as Execute does, and
// leaves where one stops; works out the next PC as Execute's end does; does
// what RunBlocks does after a block (what is fixed for the block written
// out); then takes the next block as RunBlocks's loop would (the same checks,
// the links of the block that ran) and goes on into its code. Anything else
// returns to RunBlocks where it carries on exactly (JitRun), so a block's
// code changes nothing the interpreter would not: the execution is the same
// either way, bit for bit (DCRun -statehashes compares them). What a block's
// instructions do stays their handlers' alone. Registers by role: Self the
// CPU, Ctx the TSH4JitCtx, S0 the block being run, S2 its instructions.

const
  // What the code returns (JitRun): RunBlocks's work after the last block
  // done (JitStatusDone); the last block ran to its end, its next PC in the
  // context, nothing after it done (JitStatusEnded); a handler stopped the last
  // block before instruction Done, or a fault or exception was noted after
  // all of them (JitStatusStopped).
  JitStatusDone = 0;
  JitStatusEnded = 1;
  JitStatusStopped = 2;
  JitBufferSize = 64 * 1024 * 1024;

type
  // Where the code reads and writes the CPU, the context and blocks.
  TSH4JitOffsets = record
    Ops, PC, SR, FPSCR, DelaySlot, DelayTarget, RTEPending, Sleeping: Integer;
    Jumped, Excepted, Fault, JumpTarget, FusedExtra, Instructions, NowPtr, DeadlinePtr: Integer;
    ExitRequest, IRQLevel, IdlePhase, IdleHead, IdleHits, IdleSkipped, IdleRejected, IdleSkipping: Integer;
    BlocksEnabled, Fetch, StepHook, TLBEpoch, Exits, MMUCR, PTEH, TLBChunks, BlockHead: Integer;
    CtxBlock, CtxNext, CtxDone: Integer;
    BPC, BMode, BInsts, BGenPtr, BGenPtr2, BGen, BGen2, BLink0, BLink1, BTranslated, BEpoch, BNative: Integer;
    BPhys, BNext, PRead, PPhys, PFlags, PASID: Integer;
    R, T, FR, XF, GBR, PR, MACH, MACL, FPUL: Integer;
    ReadMap, WriteMap, GenMap, FastRead, FastWrite, JournalOn, PWrite, PGen: Integer;
    SQ, SideEffects, Lenient: Integer;
    // A cached page's size as a shift (0: not a power of two).
    PageShift: Integer;
  end;

var
  JitOff: TSH4JitOffsets;

procedure JitWorkOutOffsets;

  function At(P: Pointer): Integer; inline;
  begin
    Result := Integer(NativeUInt(P));
  end;

begin
  var O := Default(TSH4JitOffsets);
  O.Ops := At(@TSH4(nil).FJitOps[0]);
  O.PC := At(@TSH4(nil).S.PC);
  O.SR := At(@TSH4(nil).S.SR);
  O.FPSCR := At(@TSH4(nil).S.FPSCR);
  O.DelaySlot := At(@TSH4(nil).S.DelaySlot);
  O.DelayTarget := At(@TSH4(nil).S.DelayTarget);
  O.RTEPending := At(@TSH4(nil).S.RTEPending);
  O.Sleeping := At(@TSH4(nil).S.Sleeping);
  O.Jumped := At(@TSH4(nil).FJumped);
  O.Excepted := At(@TSH4(nil).FExcepted);
  O.Fault := At(@TSH4(nil).FFault);
  O.JumpTarget := At(@TSH4(nil).FJumpTarget);
  O.FusedExtra := At(@TSH4(nil).FFusedExtra);
  O.Instructions := At(@TSH4(nil).InstructionsExecuted);
  O.NowPtr := At(@TSH4(nil).Now);
  O.DeadlinePtr := At(@TSH4(nil).Deadline);
  O.ExitRequest := At(@TSH4(nil).FExitRequest);
  O.IRQLevel := At(@TSH4(nil).FIRQLevel);
  O.IdlePhase := At(@TSH4(nil).FIdlePhase);
  O.IdleHead := At(@TSH4(nil).FIdleHead);
  O.IdleHits := At(@TSH4(nil).FIdleHits);
  O.IdleSkipped := At(@TSH4(nil).FIdleSkipped);
  O.IdleRejected := At(@TSH4(nil).FIdleRejected);
  O.IdleSkipping := At(@TSH4(nil).IdleSkipping);
  O.BlocksEnabled := At(@TSH4(nil).FBlocksEnabled);
  O.Fetch := At(@@TSH4(nil).FFetch);
  O.StepHook := At(@@TSH4(nil).FStepHook);
  O.TLBEpoch := At(@TSH4(nil).FTLBEpoch);
  O.Exits := At(@TSH4(nil).FJitExits[0]);
  O.MMUCR := At(@TSH4(nil).S.MMUCR);
  O.PTEH := At(@TSH4(nil).S.PTEH);
  O.TLBChunks := At(@TSH4(nil).FTLBChunks);
  O.BlockHead := At(@TSH4(nil).FBlockHead[0]);
  O.CtxBlock := At(@PSH4JitCtx(nil).Block);
  O.CtxNext := At(@PSH4JitCtx(nil).Next);
  O.CtxDone := At(@PSH4JitCtx(nil).Done);
  O.BPC := At(@PSH4Block(nil).PC);
  O.BMode := At(@PSH4Block(nil).Mode);
  O.BInsts := At(@PSH4Block(nil).Insts);
  O.BGenPtr := At(@PSH4Block(nil).GenPtr);
  O.BGenPtr2 := At(@PSH4Block(nil).GenPtr2);
  O.BGen := At(@PSH4Block(nil).Gen);
  O.BGen2 := At(@PSH4Block(nil).Gen2);
  O.BLink0 := At(@PSH4Block(nil).Link[0]);
  O.BLink1 := At(@PSH4Block(nil).Link[1]);
  O.BTranslated := At(@PSH4Block(nil).Translated);
  O.BEpoch := At(@PSH4Block(nil).Epoch);
  O.BNative := At(@PSH4Block(nil).Native);
  O.BPhys := At(@PSH4Block(nil).Phys);
  O.BNext := At(@PSH4Block(nil).Next);
  O.PRead := At(@PSH4TLBPage(nil).Read);
  O.PPhys := At(@PSH4TLBPage(nil).Phys);
  O.PFlags := At(@PSH4TLBPage(nil).Flags);
  O.PASID := At(@PSH4TLBPage(nil).ASID);
  O.R := At(@TSH4(nil).S.R[0]);
  O.T := At(@TSH4(nil).S.T);
  O.FR := At(@TSH4(nil).S.FR.U[0]);
  O.XF := At(@TSH4(nil).S.XF.U[0]);
  O.GBR := At(@TSH4(nil).S.GBR);
  O.PR := At(@TSH4(nil).S.PR);
  O.MACH := At(@TSH4(nil).S.MACH);
  O.MACL := At(@TSH4(nil).S.MACL);
  O.FPUL := At(@TSH4(nil).S.FPUL);
  O.ReadMap := At(@TSH4(nil).FReadMap[0]);
  O.WriteMap := At(@TSH4(nil).FWriteMap[0]);
  O.GenMap := At(@TSH4(nil).FGenMap[0]);
  O.FastRead := At(@TSH4(nil).FFastRead);
  O.FastWrite := At(@TSH4(nil).FFastWrite);
  O.JournalOn := At(@TSH4(nil).FJournalOn);
  O.SQ := At(@TSH4(nil).S.SQ[0, 0]);
  O.SideEffects := At(@TSH4(nil).FSideEffects);
  O.Lenient := At(@TSH4(nil).FLenient);
  O.PWrite := At(@PSH4TLBPage(nil).Write);
  O.PGen := At(@PSH4TLBPage(nil).Gen);
  O.PageShift := 0;
  for var K := 1 to 8 do
    if (1 shl K) = SizeOf(TSH4TLBPage) then
      O.PageShift := K;
  JitOff := O;
end;

procedure TSH4.SetFastArcadeJIT(Value: Boolean);
begin
  if FFastArcadeJIT = Value then
    Exit;
  // Called between frames. Blocks and their entry stub share a register
  // convention and arithmetic policy, so both must change together.
  JitDrop;
  FFastArcadeJIT := Value;
end;

procedure TSH4.SetRecompiler(Value: Boolean);
begin
  FUseJit := Value and not FJitUnavailable;
end;

function TSH4.JitReady(B: PSH4Block): Boolean;
begin
  // (RunBlocks found B to run: its code is made on its FJitHot-th entry.)
  if B.Native = nil then
  begin
    Inc(B.Runs);
    if B.Runs = FJitHot then
      JitCompile(B);
  end;
  Result := B.Native <> nil;
end;

procedure TSH4.JitCompile(B: PSH4Block);
begin
  if FJit = nil then
  begin
    // (The code takes pointers as 64 bits: on 64-bit hosts only, the
    // model's too.)
    if SizeOf(Pointer) <> 8 then
      FJit := nil
    else if JitModel then
      FJit := CreateJitModel(JitBufferSize)
    else
      FJit := CreateJitAsm(JitBufferSize);
    if FJit = nil then
    begin
      FJitUnavailable := True;
      FUseJit := False;
      Exit;
    end;
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
    if not JitModel then
    begin
      FVectorJit := CreateJitLeafAsm(4096);
      if FVectorJit <> nil then
      begin
        FTransformBounds := SH4EmitTransformBounds(FVectorJit);
        FDotBounds := SH4EmitTransformBounds(FVectorJit, True);
      end;
    end;
    {$ENDIF}
    JitWorkOutOffsets;
    // (The fields the code uses most: the run's and the state's.)
    FJit.AddWindow(JitOff.Jumped);
    FJit.AddWindow(JitOff.Ops);
    System.Move(SH4Ops, FJitOps, SizeOf(SH4Ops));
  end;
  // Room for the block's code (an access written out takes the most), else
  // all code goes and is made again.
  if not FJit.Room(4096 + B.Count * 512) then
    JitDrop;
  if not FJitShared then
    JitEmitShared;
  JitEmitBlock(B);
end;

procedure TSH4.JitDrop;
begin
  // All generated code goes; the blocks stay and get code again as they are
  // entered. Code running now (a handler cleared the blocks) goes on to its
  // block's end and back to RunBlocks: no block has code to go on into.
  if FJit = nil then
    Exit;
  for var K := 0 to FBlockCount - 1 do
  begin
    var B: PSH4Block := @FBlockChunks[K div BlockChunkSize][K mod BlockChunkSize];
    B.Native := nil;
    B.Runs := 0;
  end;
  FJit.Reset;
  FJitShared := False;
end;

{$IF Defined(CPUARM64) and Defined(ANDROID)}
type
  TSH4A64Emitter = class(TJitAsm);
{$ENDIF}

procedure TSH4.JitEmitShared;
var
  J: TJitAsm;
  O: TSH4JitOffsets;
  // Where the chaining code stops (JitStats: counted by reason, JitExits).
  NoLabel: array[0..31] of TJitLabel;
  NoReason: array[0..31] of Integer;
  NoCount: Integer;

  function No(Reason: Integer): TJitLabel;
  begin
    Result := J.NewLabel;
    NoLabel[NoCount] := Result;
    NoReason[NoCount] := Reason;
    Inc(NoCount);
  end;

  procedure EmitMapped(Fail: TJitLabel);
  begin
    // As BlockMapped for block T1 at PC T0 (T2 SR) where the cached page
    // of the PC still has the physical address the block was read from:
    // its epoch becomes the current one. Anything else to Fail.
    if O.PageShift = 0 then
    begin
      J.Jump(Fail);
      Exit;
    end;
    J.BranchTest(jcEq, jw32, JMem(jrSelf, O.MMUCR), JImm(1), Fail);
    J.Move(jw64, JT4, JMem(jrSelf, O.TLBChunks));
    J.BranchTest(jcEq, jw64, JT4, JT4, Fail);
    // T5: TLBIndex.
    J.Move(jw32, JT5, JT0);
    var P3 := J.NewLabel;
    var HaveIndex := J.NewLabel;
    J.Branch(jcAboveEq, jw32, JT0, JImm($80000000), P3);
    J.Shift(jsShr, jw32, jrT5, 12);
    J.Jump(HaveIndex);
    J.Bind(P3);
    J.Branch(jcBelow, jw32, JT0, JImm($C0000000), Fail);
    J.Branch(jcAboveEq, jw32, JT0, JImm($E0000000), Fail);
    J.Alu(jaSub, jw32, JT5, JImm($C0000000));
    J.Shift(jsShr, jw32, jrT5, 12);
    J.Alu(jaAdd, jw32, JT5, JImm($80000));
    J.Bind(HaveIndex);
    // T4: the page (its chunk allocated).
    J.Move(jw32, JT6, JT5);
    J.Shift(jsShr, jw32, jrT6, 12);
    J.Shift(jsShl, jw64, jrT6, 3);
    J.Alu(jaAdd, jw64, JT6, JT4);
    J.Move(jw64, JT4, JMem(jrT6, 0));
    J.BranchTest(jcEq, jw64, JT4, JT4, Fail);
    J.Alu(jaAnd, jw32, JT5, JImm(4095));
    J.Shift(jsShl, jw64, jrT5, O.PageShift);
    J.Alu(jaAdd, jw64, JT4, JT5);
    // Usable now (TLBPage): this address space's or shared, privileged only
    // in privileged mode; readable.
    J.Move(jw8, JT5, JMem(jrT4, O.PFlags));
    var AnySpace := J.NewLabel;
    J.BranchTest(jcNe, jw32, JT5, JImm(SH4PageShared), AnySpace);
    J.Move(jw8, JT6, JMem(jrSelf, O.PTEH));
    J.Branch(jcNe, jw8, JT6, JMem(jrT4, O.PASID), Fail);
    J.Bind(AnySpace);
    var Allowed := J.NewLabel;
    J.BranchTest(jcEq, jw32, JT5, JImm(SH4PagePrivileged), Allowed);
    J.BranchTest(jcEq, jw32, JT2, JImm(SRMD), Fail);
    J.Bind(Allowed);
    J.Move(jw64, JT5, JMem(jrT4, O.PRead));
    J.BranchTest(jcEq, jw64, JT5, JT5, Fail);
    J.Move(jw32, JT5, JMem(jrT4, O.PPhys));
    J.Move(jw32, JT6, JT0);
    J.Alu(jaAnd, jw32, JT6, JImm($FFF));
    J.Alu(jaOr, jw32, JT5, JT6);
    J.Branch(jcNe, jw32, JT5, JMem(jrT1, O.BPhys), Fail);
    J.Move(jw32, JT5, JMem(jrSelf, O.TLBEpoch));
    J.Move(jw32, JMem(jrT1, O.BEpoch), JT5);
  end;

begin
  NoCount := 0;
  // The code every block's code shares: the entry (Invoke'd with the CPU,
  // the context, the block's code and the block: to the code with the block
  // in T1); the way back to RunBlocks (T1 the instructions done shl 2 or the
  // status, S0 the last block); the chaining code (JitStatusDone where it stops).
  J := FJit;
  O := JitOff;
  J.ForgetLabels;
  J.Align(16);
  FJitEnter := J.Offset;
  {$IF Defined(CPUARM64) and Defined(ANDROID)}
  if FFastArcadeJIT and J.HasNormalSingle then
  begin
    // EnterJump ABI, reserving callee-saved S4 (x26) for the page
    // table across linked blocks and calls into Pascal handlers.
    J.Enter;
    J.Move(jw64, JS4, JAddr(jrSelf, O.ReadMap));
    TSH4A64Emitter(J).D($AA0303E9); // mov x9,x3
    TSH4A64Emitter(J).D($D61F0040); // br x2
  end
  else
  {$ENDIF}
    J.EnterJump;
  J.Align(16);
  FJitReturn := J.Offset;
  J.Move(jw32, JT0, JT1);
  J.Alu(jaAnd, jw32, JT0, JImm(3));
  J.Shift(jsShr, jw32, jrT1, 2);
  J.Move(jw32, JMem(jrCtx, O.CtxDone), JT1);
  J.Move(jw64, JMem(jrCtx, O.CtxBlock), JS0);
  J.Leave(JT0);

  // After a block (S0) and RunBlocks's work after it (S.PC its next PC): the
  // next block as RunBlocks's loop takes it, by the links of the block that
  // ran, else as FindBlock finds it (and RunBlocks links it). Back to
  // RunBlocks for anything it does more than look: an exit request, the
  // deadline, a probe's loop head, an interrupt to take, sleep, a delay slot
  // or no blocks to run; a block not found, or whose code was written or
  // whose translation changed (where BlockMapped would not find it as before
  // in the cached pages), or that has no code.
  J.Align(16);
  // Inline operations and the pure vector handlers cannot install a
  // hook, sleep or change SR. FSCHG and any call of a slow handler take
  // the full path. T0 still holds the PC, T2 the updated scheduler time.
  // Leave interrupts, probes and translation to the regular chain.
  FJitDirect := J.Offset;
  var Full := J.NewLabel;
  J.BranchTest(jcNe, jw8, JMem(jrSelf, O.ExitRequest), JImm($FF), No(0));
  J.Move(jw64, JT1, JMem(jrSelf, O.DeadlinePtr));
  J.Branch(jcGe, jw64, JT2, JMem(jrT1, 0), No(1));
  J.BranchTest(jcNe, jw32, JMem(jrSelf, O.IdlePhase), JImm(-1), Full);
  J.BranchTest(jcNe, jw32, JMem(jrSelf, O.IRQLevel), JImm(-1), Full);
  J.BranchTest(jcNe, jw8, JMem(jrSelf, O.DelaySlot), JImm($FF), Full);
  var Alternate := J.NewLabel;
  var CheckMode := J.NewLabel;
  J.Move(jw64, JT1, JMem(jrS0, O.BLink0));
  J.BranchTest(jcEq, jw64, JT1, JT1, Alternate);
  J.Branch(jcEq, jw32, JT0, JMem(jrT1, O.BPC), CheckMode);
  J.Bind(Alternate);
  J.Move(jw64, JT1, JMem(jrS0, O.BLink1));
  J.BranchTest(jcEq, jw64, JT1, JT1, Full);
  J.Branch(jcNe, jw32, JT0, JMem(jrT1, O.BPC), Full);
  J.Bind(CheckMode);
  J.Branch(jcNe, jw32, JT3, JMem(jrT1, O.BMode), Full);
  var Mapped := J.NewLabel;
  J.BranchTest(jcEq, jw8, JMem(jrT1, O.BTranslated), JImm($FF), Mapped);
  J.Move(jw32, JT4, JMem(jrSelf, O.TLBEpoch));
  J.Branch(jcNe, jw32, JT4, JMem(jrT1, O.BEpoch), Full);
  J.Bind(Mapped);
  J.Move(jw64, JT4, JMem(jrT1, O.BGenPtr));
  J.Move(jw64, JT5, JMem(jrT1, O.BGenPtr2));
  J.Move(jw64, JT6, JMem(jrT1, O.BNative));
  J.Move(jw32, JT4, JMem(jrT4, 0));
  J.Move(jw32, JT5, JMem(jrT5, 0));
  J.Branch(jcNe, jw32, JT4, JMem(jrT1, O.BGen), Full);
  J.Branch(jcNe, jw32, JT5, JMem(jrT1, O.BGen2), Full);
  J.BranchTest(jcEq, jw64, JT6, JT6, No(7));
  J.JumpIndirect(JT6);
  J.Bind(Full);
  FJitChain := J.Offset;
  var Back := J.NewLabel;
  J.BranchTest(jcNe, jw8, JMem(jrSelf, O.ExitRequest), JImm($FF), No(0));
  J.Move(jw64, JT0, JMem(jrSelf, O.NowPtr));
  J.Move(jw64, JT0, JMem(jrT0, 0));
  J.Move(jw64, JT1, JMem(jrSelf, O.DeadlinePtr));
  J.Branch(jcGe, jw64, JT0, JMem(jrT1, 0), No(1));
  // T0: the PC.
  J.Move(jw32, JT0, JMem(jrSelf, O.PC));
  var NoProbe := J.NewLabel;
  J.BranchTest(jcEq, jw32, JMem(jrSelf, O.IdlePhase), JImm(-1), NoProbe);
  J.Branch(jcEq, jw32, JT0, JMem(jrSelf, O.IdleHead), No(2));
  J.Move(jw64, JT1, JMem(jrSelf, O.NowPtr));
  J.Move(jw64, JT1, JMem(jrT1, 0));
  J.Alu(jaSub, jw64, JT1, JMem(jrSelf, NativeInt(@TSH4(nil).FIdleNow0)));
  J.Branch(jcGt, jw64, JT1, JImm(512), No(2));
  J.Bind(NoProbe);
  // T2: SR.
  J.Move(jw32, JT2, JMem(jrSelf, O.SR));
  J.Move(jw32, JT1, JT2);
  J.Shift(jsShr, jw32, jrT1, 4);
  J.Alu(jaAnd, jw32, JT1, JImm(15));
  var NoIRQ := J.NewLabel;
  J.Branch(jcLe, jw32, JMem(jrSelf, O.IRQLevel), JT1, NoIRQ);
  J.BranchTest(jcEq, jw32, JT2, JImm(SRBL), No(3));
  J.Bind(NoIRQ);
  J.BranchTest(jcNe, jw8, JMem(jrSelf, O.Sleeping), JImm($FF), No(4));
  J.BranchTest(jcNe, jw8, JMem(jrSelf, O.DelaySlot), JImm($FF), No(4));
  J.BranchTest(jcEq, jw8, JMem(jrSelf, O.BlocksEnabled), JImm($FF), No(4));
  J.BranchTest(jcNe, jw64, JMem(jrSelf, O.Fetch), JImm(-1), No(4));
  J.BranchTest(jcNe, jw64, JMem(jrSelf, O.StepHook), JImm(-1), No(4));
  // T3: Mode.
  J.Move(jw32, JT3, JT2);
  J.Shift(jsShr, jw32, jrT3, 30);
  J.Alu(jaAnd, jw32, JT3, JImm(ModeMD));
  J.Move(jw32, JT4, JT2);
  J.Shift(jsShr, jw32, jrT4, 14);
  J.Alu(jaAnd, jw32, JT4, JImm(ModeFD));
  J.Alu(jaOr, jw32, JT3, JT4);
  J.Move(jw32, JT4, JMem(jrSelf, O.FPSCR));
  J.Shift(jsShr, jw32, jrT4, 17);
  J.Alu(jaAnd, jw32, JT4, JImm(ModePR or ModeSZ));
  J.Alu(jaOr, jw32, JT3, JT4);
  // T1: the block linked (the first link, else the second).
  var Second := J.NewLabel;
  var Linked := J.NewLabel;
  var Find := J.NewLabel;
  J.Move(jw64, JT1, JMem(jrS0, O.BLink0));
  J.BranchTest(jcEq, jw64, JT1, JT1, Second);
  J.Branch(jcNe, jw32, JT0, JMem(jrT1, O.BPC), Second);
  J.Branch(jcEq, jw32, JT3, JMem(jrT1, O.BMode), Linked);
  J.Bind(Second);
  J.Move(jw64, JT1, JMem(jrS0, O.BLink1));
  J.BranchTest(jcEq, jw64, JT1, JT1, Find);
  J.Branch(jcNe, jw32, JT0, JMem(jrT1, O.BPC), Find);
  J.Branch(jcNe, jw32, JT3, JMem(jrT1, O.BMode), Find);
  J.Bind(Linked);
  var Revalidate := J.NewLabel;
  var Verified := J.NewLabel;
  // Its code unwritten (BlockValid), then its translation (BlockMapped:
  // where the cached page of its PC still has the physical address it was
  // read from, its epoch the current one).
  J.Move(jw64, JT4, JMem(jrT1, O.BGenPtr));
  J.Move(jw32, JT4, JMem(jrT4, 0));
  J.Branch(jcNe, jw32, JT4, JMem(jrT1, O.BGen), Revalidate);
  J.Move(jw64, JT4, JMem(jrT1, O.BGenPtr2));
  J.Move(jw32, JT4, JMem(jrT4, 0));
  J.Branch(jcNe, jw32, JT4, JMem(jrT1, O.BGen2), Revalidate);
  J.Bind(Verified);
  var Current := J.NewLabel;
  J.BranchTest(jcEq, jw8, JMem(jrT1, O.BTranslated), JImm($FF), Current);
  J.Move(jw32, JT4, JMem(jrSelf, O.TLBEpoch));
  J.Branch(jcEq, jw32, JT4, JMem(jrT1, O.BEpoch), Current);
  EmitMapped(No(6));
  J.Bind(Current);
  J.Move(jw64, JT4, JMem(jrT1, O.BNative));
  J.BranchTest(jcEq, jw64, JT4, JT4, No(7));
  J.JumpIndirect(JT4);

  // Data and instructions often share a page. On generation changes
  // compare the actual bytes as in RunBlocks. Keep the old block in S0
  // until the successor is known to be both valid and mapped.
  J.Bind(Revalidate);
  J.Move(jw64, JS1, JT1);
  J.Call(@TSH4.BlockValid, [JSelf, JS1]);
  J.BranchTest(jcEq, jw8, JT0, JT0, No(5));
  J.Move(jw64, JT1, JS1);
  J.Move(jw32, JT0, JMem(jrSelf, O.PC));
  J.Move(jw32, JT2, JMem(jrSelf, O.SR));
  J.Jump(Verified);

  // No link: FindBlock's block (the first of this PC and mode in its
  // bucket) where it is current with no more checks (its translation's
  // epoch the current one, its code unwritten); RunBlocks puts it first in
  // the links of the block that ran.
  J.Bind(Find);
  J.Move(jw32, JT4, JT0);
  J.Shift(jsShr, jw32, jrT4, 1);
  J.Alu(jaAnd, jw32, JT4, JImm(BlockBuckets - 1));
  J.Shift(jsShl, jw64, jrT4, 3);
  J.Alu(jaAdd, jw64, JT4, JSelf);
  J.Move(jw64, JT1, JMem(jrT4, O.BlockHead));
  var Walk := J.NewLabel;
  var Found := J.NewLabel;
  var NextInBucket := J.NewLabel;
  J.Bind(Walk);
  J.BranchTest(jcEq, jw64, JT1, JT1, No(8));
  J.Branch(jcNe, jw32, JT0, JMem(jrT1, O.BPC), NextInBucket);
  J.Branch(jcEq, jw32, JT3, JMem(jrT1, O.BMode), Found);
  J.Bind(NextInBucket);
  J.Move(jw64, JT1, JMem(jrT1, O.BNext));
  J.Jump(Walk);
  J.Bind(Found);
  var Unmapped := J.NewLabel;
  J.BranchTest(jcEq, jw8, JMem(jrT1, O.BTranslated), JImm($FF), Unmapped);
  J.Move(jw32, JT4, JMem(jrSelf, O.TLBEpoch));
  J.Branch(jcEq, jw32, JT4, JMem(jrT1, O.BEpoch), Unmapped);
  EmitMapped(No(11));
  J.Bind(Unmapped);
  J.Move(jw64, JT4, JMem(jrT1, O.BGenPtr));
  J.Move(jw32, JT4, JMem(jrT4, 0));
  J.Branch(jcNe, jw32, JT4, JMem(jrT1, O.BGen), No(9));
  J.Move(jw64, JT4, JMem(jrT1, O.BGenPtr2));
  J.Move(jw32, JT4, JMem(jrT4, 0));
  J.Branch(jcNe, jw32, JT4, JMem(jrT1, O.BGen2), No(9));
  J.Move(jw64, JT4, JMem(jrT1, O.BNative));
  J.BranchTest(jcEq, jw64, JT4, JT4, No(10));
  J.Move(jw64, JT5, JMem(jrS0, O.BLink0));
  J.Move(jw64, JMem(jrS0, O.BLink1), JT5);
  J.Move(jw64, JMem(jrS0, O.BLink0), JT1);
  J.JumpIndirect(JT4);

  for var K := 0 to NoCount - 1 do
  begin
    J.Bind(NoLabel[K]);
    if JitStats then
      J.Alu(jaAdd, jw64, JMem(jrSelf, O.Exits + NoReason[K] * 8), JImm(1));
    J.Jump(Back);
  end;
  J.Bind(Back);
  J.Move(jw32, JT1, JImm(JitStatusDone));
  J.JumpTo(FJitReturn);
  J.ForgetLabels;
  J.Flush;
  FJitShared := True;
end;

function IsCopyLoop(B: PSH4Block): Boolean;
begin
  Result := False;
  if (B.Words <> B.Count) or not (B.Count in [5, 6]) then
    Exit;
  var I := B.Insts;
  var Src := I[0].M;
  var Tmp := I[0].N;
  var Dst, Count: Integer;
  if B.Count = 5 then
  begin
    // MOV.L @src+,tmp / DT count / MOV.L tmp,@dst / BF/S / ADD #4,dst
    Dst := I[2].N;
    Count := I[1].N;
    if (TOp(I[0].Kind) <> oMOVLP) or (TOp(I[1].Kind) <> oDT) or
      (TOp(I[2].Kind) <> oMOVLS) or (I[2].M <> Tmp) or
      (TOp(I[3].Kind) <> oBFS) or (I[3].Imm <> B.PC) or
      (TOp(I[4].Kind) <> oADDI) or (I[4].N <> Dst) or (I[4].Imm <> 4) then
      Exit;
  end
  else
  begin
    Dst := I[1].N;
    Count := I[3].N;
    if (I[1].M <> Tmp) or (TOp(I[2].Kind) <> oADDI) or (I[2].N <> Dst) then
      Exit;
    if TOp(I[0].Kind) = oMOVBP then
    begin
      // MOV.B @src+,tmp / MOV.B tmp,@dst / ADD #1,dst /
      // TST count,count / BF/S / ADD #-1,count
      if (TOp(I[1].Kind) <> oMOVBS) or (I[2].Imm <> 1) or
        (TOp(I[3].Kind) <> oTST) or (I[3].M <> Count) or
        (TOp(I[4].Kind) <> oBFS) or (I[4].Imm <> B.PC) or
        (TOp(I[5].Kind) <> oADDI) or (I[5].N <> Count) or (I[5].Imm <> $FFFFFFFF) then
        Exit;
    end
    else
      // MOV.L @src+,tmp / MOV.L tmp,@dst / ADD #4,dst /
      // ADD #-1,count / CMP/PL count / BT
      if (TOp(I[0].Kind) <> oMOVLP) or (TOp(I[1].Kind) <> oMOVLS) or (I[2].Imm <> 4) or
      (TOp(I[3].Kind) <> oADDI) or (I[3].Imm <> $FFFFFFFF) or
      (TOp(I[4].Kind) <> oCMPPL) or (I[4].N <> Count) or
      (TOp(I[5].Kind) <> oBT) or (I[5].Imm <> B.PC) then
      Exit;
  end;
  Result := (Src <> Tmp) and (Dst <> Tmp) and (Count <> Tmp) and
    (Src <> Dst) and (Count <> Src) and (Count <> Dst);
end;

procedure TSH4.JitCopyLoop(B: PSH4Block);
begin
  // Leave the next iteration (including a possible probe or exception)
  // to the original block. Only taken back edges can be coalesced.
  if FJournalOn or (FIdlePhase <> 0) or (FIdleSkipped = B.PC) or FExitRequest or FFault or S.RTEPending then
    Exit;
  var I := B.Insts;
  var Step := B.Words;
  var Bytes := TOp(I[0].Kind) = oMOVBP;
  var Counter := I[3].N;
  var Target := I[1].N;
  if Step = 5 then
  begin
    Counter := I[1].N;
    Target := I[2].N;
  end;
  var Count := Integer(S.R[Counter]);
  if Count < 2 then
    Exit;
  var Hits := -1;
  if FIdleHead = B.PC then
    Hits := FIdleHits;
  if Hits >= 15 then
    Exit;
  var N := Min(Count - 1, 15 - Hits);
  var Available := Deadline^ - Now^ - 1;
  if Available < N * Step then
  begin
    if Available < Step then
      Exit;
    N := Integer(Available div Step);
  end;
  var Src := S.R[I[0].M];
  var Dst := S.R[Target];
  var Size := N;
  if not Bytes then
  begin
    if ((Src or Dst) and 3) <> 0 then
      Exit;
    Size := N * 4;
  end;
  if ((Src and $FFF) + Cardinal(Size) > $1000) or ((Dst and $FFF) + Cardinal(Size) > $1000) then
    Exit;
  var ReadPage := FReadMap[Src shr 16];
  if ReadPage = nil then
    Exit;
  var FromPtr := ReadPage + (Src and $FFFF);
  var WritePage := FWriteMap[Dst shr 16];
  if WritePage = nil then
  begin
    // Sequential MOV.L stores fill the two queues. Keep the 64-byte
    // wrap and side-effect count of WriteMiss. PREF still runs separately.
    if Bytes or FLenient or ((Dst and $FC000000) <> $E0000000) then
      Exit;
    for var K := 0 to N - 1 do
    begin
      var A := Dst + Cardinal(K * 4);
      S.SQ[(A shr 5) and 1, (A shr 2) and 7] := PCardinal(FromPtr)[K];
    end;
    Inc(FSideEffects, N);
  end
  else
  begin
    var Gen: PCardinal := @FGenMap[Dst shr 16][(Dst shr 12) and 15];
    if (Gen = B.GenPtr) or (Gen = B.GenPtr2) then
      Exit;
    // Forward order matters for overlaps and mirrored RAM.
    var ToPtr := WritePage + (Dst and $FFFF);
    if Bytes then
      for var K := 0 to N - 1 do
        ToPtr[K] := FromPtr[K]
    else
      for var K := 0 to N - 1 do
        PCardinal(ToPtr)[K] := PCardinal(FromPtr)[K];
    Inc(Gen^, N);
  end;
  // tmp is overwritten by the first instruction of the next iteration.
  // Read the copied value from the destination for overlapping ranges.
  if Bytes then
    S.R[I[0].N] := Cardinal(Integer(ShortInt((WritePage + (Dst and $FFFF) + N - 1)^)))
  else if WritePage <> nil then
    S.R[I[0].N] := PCardinal(WritePage + (Dst and $FFFF))[N - 1]
  else
    S.R[I[0].N] := PCardinal(FromPtr)[N - 1];
  Inc(S.R[I[0].M], Size);
  Inc(S.R[Target], Size);
  Dec(S.R[Counter], N);
  if Bytes or (Step = 5) then
  begin
    S.T := 0;
    S.DelayTarget := B.PC;
  end
  else
  begin
    S.T := 1;
    FJumpTarget := B.PC;
  end;
  FIdleHead := B.PC;
  FIdleHits := Hits + N;
  Inc(Now^, N * Step);
  Inc(InstructionsExecuted, N * Step);
end;

function IsTableScan(B: PSH4Block; out Jump, Tail: PSH4Block): Boolean;
begin
  // Counted search of a table of 8-byte records. The straight path
  // tests the first word for zero, skips the handler (BRA/NOP), then
  // increments a memory index and compares it with a signed limit.
  // Match the decoded data flow, not guest addresses or ROM contents.
  Result := False;
  if (B.Count <> 9) or (B.Words <> 9) or B.Translated then
    Exit;
  var I := B.Insts;
  var Base := I[0].M;
  var Index := I[0].N;
  var Table := I[3].N;
  var Value := I[6].N;
  if (Base = Index) or (Base = Table) or (Base = Value) or (Index = Table) or
    (Index = Value) or (Table = Value) or (TOp(I[0].Kind) <> oMOVLL4) or
    (TOp(I[1].Kind) <> oSHLL2) or (I[1].N <> Index) or
    (TOp(I[2].Kind) <> oSHLL) or (I[2].N <> Index) or
    (TOp(I[3].Kind) <> oMOVLPC) or (TOp(I[4].Kind) <> oADD) or
    (I[4].N <> Index) or (I[4].M <> Table) or
    (TOp(I[5].Kind) <> oMOVLS4) or (I[5].N <> Base) or (I[5].M <> Index) or
    (I[5].Imm = I[0].Imm) or (TOp(I[6].Kind) <> oMOVLL) or (I[6].M <> Index) or
    (TOp(I[7].Kind) <> oTST) or (I[7].N <> Value) or (I[7].M <> Value) or
    (TOp(I[8].Kind) <> oBF) then
    Exit;
  Jump := B.Link[0];
  if (Jump = nil) or (Jump.PC <> B.PC + 18) then
    Jump := B.Link[1];
  if (Jump = nil) or (Jump.PC <> B.PC + 18) or Jump.Translated or
    (Jump.Count <> 2) or (Jump.Words <> 2) or (TOp(Jump.Insts[0].Kind) <> oBRA) or
    (TOp(Jump.Insts[1].Kind) <> oNOP) then
    Exit;
  Tail := Jump.Link[0];
  if (Tail = nil) or Tail.Translated or (Tail.PC <> Jump.Insts[0].Imm) or
    (Tail.PC < Jump.PC + 4) or (Tail.PC - B.PC > IdleReach - 14) or
    (Tail.Count <> 7) or (Tail.Words <> 7) then
    Exit;
  var T := Tail.Insts;
  Result := (TOp(T[0].Kind) = oMOVLL4) and (T[0].N = Value) and (T[0].M = Base) and
    (T[0].Imm = I[0].Imm) and (TOp(T[1].Kind) = oADDI) and (T[1].N = Value) and (T[1].Imm = 1) and
    (TOp(T[2].Kind) = oMOVLS4) and (T[2].M = Value) and (T[2].N = Base) and (T[2].Imm = I[0].Imm) and
    (TOp(T[3].Kind) = oMOVI) and (T[3].N = Table) and (Integer(T[3].Imm) > 0) and
    (TOp(T[4].Kind) = oMOVLL4) and (T[4].N = Index) and (T[4].M = Base) and (T[4].Imm = I[0].Imm) and
    (TOp(T[5].Kind) = oCMPGE) and (T[5].N = Index) and (T[5].M = Table) and
    (TOp(T[6].Kind) = oBF) and (T[6].Imm = B.PC);
end;

procedure TSH4.JitScanTable(B, Jump, Tail: PSH4Block);
begin
  // As in JitCopyLoop, leave at least one iteration to the normal path.
  // The other blocks' pointers live exactly as long as B's native code.
  if FJournalOn or (FIdlePhase <> 0) or (FIdleSkipped = B.PC) or FExitRequest or FFault or
    S.RTEPending or (Jump.Mode <> B.Mode) or (Tail.Mode <> B.Mode) then
    Exit;
  var Hits := -1;
  if FIdleHead = B.PC then
    Hits := FIdleHits;
  if Hits >= 15 then
    Exit;
  var I := B.Insts;
  var A := S.R[I[0].M] + I[0].Imm;
  var D := S.R[I[0].M] + I[5].Imm;
  var L := I[3].Imm;
  if (((A or D or L) and 3) <> 0) or ((A xor D) >= $1000) then
    Exit;
  var Stack := FWriteMap[A shr 16];
  var Literal := FReadMap[L shr 16];
  if (Stack = nil) or (Stack <> FReadMap[A shr 16]) or (Literal = nil) then
    Exit;
  var Gen: PCardinal := @FGenMap[A shr 16][(A shr 12) and 15];
  if (Gen = B.GenPtr) or (Gen = B.GenPtr2) or (Gen = Jump.GenPtr) or
    (Gen = Jump.GenPtr2) or (Gen = Tail.GenPtr) or (Gen = Tail.GenPtr2) or
    (Gen = @FGenMap[L shr 16][(L shr 12) and 15]) then
    Exit;
  var Counter := PCardinal(Stack + (A and $FFFF));
  var Start := Counter^;
  var Limit := Tail.Insts[3].Imm;
  if Start >= Limit - 1 then
    Exit;
  var N := Min(15 - Hits, Integer(Limit - Start - 1));
  var Available := Deadline^ - Now^ - 1;
  if Available < N * 18 then
  begin
    if Available < 18 then
      Exit;
    N := Integer(Available div 18);
  end;
  var Address := PCardinal(Literal + (L and $FFFF))^ + Start * 8;
  if FFastArcadeJIT then
    N := Min(N, Integer(($1000 - (Address and $FFF)) div 8));
  if (N = 0) or ((Address and 3) <> 0) or ((Address and $FFF) + Cardinal(N * 8) > $1000) then
    Exit;
  var Page := FReadMap[Address shr 16];
  if Page = nil then
    Exit;
  // Some stacks share the table's physical page. Include mirrored
  // mappings and prove both stores disjoint from all table reads.
  if Gen = @FGenMap[Address shr 16][(Address shr 12) and 15] then
  begin
    var First := Address and $FFF;
    var After := First + Cardinal(N * 8);
    if (((A and $FFF) >= First) and ((A and $FFF) < After)) or
      (((D and $FFF) >= First) and ((D and $FFF) < After)) then
      Exit;
  end;
  if not BlockValid(Jump) or not BlockValid(Tail) then
    Exit;
  var Entries := PCardinal(Page + (Address and $FFFF));
  var K := 0;
  while (K < N) and (Entries[K * 2] = 0) do
    Inc(K);
  if K = 0 then
    Exit;
  // Some arcade schedulers continuously poll a 16-slot callback
  // table. In Fast mode charge an extra polling interval if all slots
  // are empty. Inspect only direct memory within the same 64 KiB map,
  // even when a 4 KiB page boundary split the scan. No callbacks are
  // bypassed and the unbatched last iteration still executes.
  if FFastArcadeJIT and (Start = 0) and (Limit = 16) and ((Address and $FFFF) <= $FF80) then
  begin
    var Empty := K;
    while (Empty < 16) and (Entries[Empty * 2] = 0) do
      Inc(Empty);
    if Empty = 16 then
    begin
      var Wait := Min(Available - K * 18, Int64(4096));
      Inc(Now^, Wait);
      Inc(IdleCyclesSkipped, Wait);
    end;
  end;
  // No stack aliases with code, literal or table. Commit the last
  // values and account for every store, including overwritten words.
  PCardinal(Stack + (D and $FFFF))^ := Address + Cardinal((K - 1) * 8);
  Counter^ := Start + Cardinal(K);
  Inc(Gen^, K * 2);
  S.R[I[0].N] := Counter^;
  S.R[I[6].N] := Counter^;
  S.R[I[3].N] := Limit;
  S.T := 0;
  S.DelayTarget := Tail.PC;
  FJumpTarget := B.PC;
  FIdleHead := B.PC;
  FIdleHits := Hits + K;
  Inc(Now^, K * 18);
  Inc(InstructionsExecuted, K * 18);
end;

procedure TSH4.JitEmitBlock(B: PSH4Block);
var
  J: TJitAsm;
  O: TSH4JitOffsets;
  // Where the code leaves after a handler's stop before each instruction,
  // and after all of them (a fault or exception noted).
  Stop: array[0..MaxBlockInsts + 1] of TJitLabel;

  // Consecutive postincrement loads or predecrement stores share a
  // direct-page lookup. A boundary, misalignment, journal or missing
  // mapping takes the original sequence with per-instruction faults.

  function EmitTransferGroup(Start: Integer; out Done: TJitLabel): Integer;
  var
    Fields: array[0..MaxBlockInsts - 1] of Integer;
  begin
    Result := 0;
    var First := B.Insts + Start;
    var Push := TOp(First.Kind) in [oMOVLM, oFMOVSTM, oSTCMBANK];
    if not Push and not (TOp(First.Kind) in [oMOVLP, oFMOVLDP, oLDCMBANK]) then
      Exit;
    var Base := First.N;
    if TOp(First.Kind) in [oMOVLP, oFMOVLDP] then
      Base := First.M;
    var Count := 0;
    for var K := Start to B.Count - 1 do
    begin
      var I := B.Insts + K;
      var Disp: Integer;
      case TOp(I.Kind) of
        oMOVLM:
          begin
            if not Push or (I.N <> Base) or (I.M = Base) then
              Break;
            Disp := O.R + Integer(I.M) * 4;
          end;
        oMOVLP:
          begin
            if Push or (I.M <> Base) or (I.N = Base) then
              Break;
            Disp := O.R + Integer(I.N) * 4;
          end;
        oFMOVSTM:
          begin
            if not Push or (I.N <> Base) then
              Break;
            Disp := O.FR + Integer(I.M) * 4;
          end;
        oFMOVLDP:
          begin
            if Push or (I.M <> Base) then
              Break;
            Disp := O.FR + Integer(I.N) * 4;
          end;
        oSTCMBANK, oLDCMBANK:
          begin
            if (Push <> (TOp(I.Kind) = oSTCMBANK)) or (I.N <> Base) then
              Break;
            Disp := NativeInt(@TSH4(nil).S.RBank[I.M]);
          end;
      else
        Break;
      end;
      Fields[Count] := Disp;
      Inc(Count);
    end;
    if Count < 3 then
      Exit;
    var Slow := J.NewLabel;
    Done := J.NewLabel;
    var Addr := JMem(jrSelf, O.R + Integer(Base) * 4);
    J.Move(jw32, JT0, Addr);
    J.BranchTest(jcNe, jw32, JT0, JImm(3), Slow);
    if Push then
    begin
      J.BranchTest(jcNe, jw8, JMem(jrSelf, O.JournalOn), JImm($FF), Slow);
      J.Alu(jaSub, jw32, JT0, JImm(Count * 4));
      // Reversed runs of FMOV.S stores often build an entire vertex in
      // the store queues. A single 64-byte window is contiguous in S.SQ.
      // Keep wraparound, journalled and lenient accesses on the old path.
      if FFastArcadeJIT and (Count <= 16) then
      begin
        var Normal := J.NewLabel;
        J.Move(jw32, JT1, JT0);
        J.Shift(jsShr, jw32, jrT1, 26);
        J.Branch(jcNe, jw32, JT1, JImm($38), Normal);
        J.BranchTest(jcNe, jw8, JMem(jrSelf, O.Lenient), JImm($FF), Slow);
        J.Move(jw32, JT3, JT0);
        J.Alu(jaAnd, jw32, JT3, JImm($3C));
        J.Branch(jcAbove, jw32, JT3, JImm(64 - Count * 4), Slow);
        J.Alu(jaAdd, jw64, JT3, JSelf);
        for var K := 0 to Count - 1 do
        begin
          J.Move(jw32, JT4, JMem(jrSelf, Fields[K]));
          J.Move(jw32, JMem(jrT3, O.SQ + (Count - 1 - K) * 4), JT4);
        end;
        J.Alu(jaAdd, jw32, JMem(jrSelf, O.SideEffects), JImm(Count));
        J.Move(jw32, Addr, JT0);
        J.Jump(Done);
        J.Bind(Normal);
      end;
    end;
    J.Move(jw32, JT1, JT0);
    J.Alu(jaAnd, jw32, JT1, JImm($FFF));
    J.Branch(jcAbove, jw32, JT1, JImm(4096 - Count * 4), Slow);
    J.Move(jw32, JT2, JT0);
    J.Shift(jsShr, jw32, jrT2, 16);
    J.Shift(jsShl, jw64, jrT2, 3);
    J.Alu(jaAdd, jw64, JT2, JSelf);
    if Push then
      J.Move(jw64, JT3, JMem(jrT2, O.WriteMap))
    else
      J.Move(jw64, JT3, JMem(jrT2, O.ReadMap));
    J.BranchTest(jcEq, jw64, JT3, JT3, Slow);
    J.Move(jw32, JT1, JT0);
    J.Alu(jaAnd, jw32, JT1, JImm($FFFF));
    J.Alu(jaAdd, jw64, JT3, JT1);
    for var K := 0 to Count - 1 do
      if Push then
      begin
        J.Move(jw32, JT4, JMem(jrSelf, Fields[K]));
        J.Move(jw32, JMem(jrT3, (Count - 1 - K) * 4), JT4);
      end
      else
      begin
        J.Move(jw32, JT4, JMem(jrT3, K * 4));
        J.Move(jw32, JMem(jrSelf, Fields[K]), JT4);
      end;
    if Push then
    begin
      J.Move(jw64, JT3, JMem(jrT2, O.GenMap));
      J.Shift(jsShr, jw32, jrT1, 12);
      J.Shift(jsShl, jw64, jrT1, 2);
      J.Alu(jaAdd, jw64, JT3, JT1);
      J.Alu(jaAdd, jw32, JMem(jrT3, 0), JImm(Count));
    end
    else
      J.Alu(jaAdd, jw32, JT0, JImm(Count * 4));
    J.Move(jw32, Addr, JT0);
    J.Jump(Done);
    J.Bind(Slow);
    Result := Count;
  end;

begin
  J := FJit;
  O := JitOff;
  J.ForgetLabels;
  J.Align(16);
  var Code := J.Here;
  var Direct := not JitCallsOnly;
  var ExitMode := B.Mode;
  {$IF Defined(CPUARM64) and Defined(ANDROID)}
  var TailInst := B.Insts + (B.Count - 1);
  var SelectPC := FFastArcadeJIT and J.HasNormalSingle and Direct and
    ((TailInst.Flags and IFSlot) = 0) and
    (((TOp(TailInst.Kind) = oBT) and (FJitOps[Ord(oBT)] = @TSH4.OpBT)) or
    ((TOp(TailInst.Kind) = oBF) and (FJitOps[Ord(oBF)] = @TSH4.OpBF)));
  {$ENDIF}
  J.Move(jw32, JS3, JImm(0));
  J.Move(jw64, JS0, JT1);
  J.Move(jw64, JS2, JMem(jrS0, O.BInsts));
  J.Move(jw8, JMem(jrSelf, O.Jumped), JImm(0));
  J.Move(jw8, JMem(jrSelf, O.Excepted), JImm(0));
  if not JitCallsOnly then
  begin
    var Jump, ScanTail: PSH4Block;
    if IsCopyLoop(B) then
      J.Call(@TSH4.JitCopyLoop, [JSelf, JS0])
    else if IsTableScan(B, Jump, ScanTail) then
      J.Call(@TSH4.JitScanTable, [JSelf, JS0, JImm(NativeInt(Jump)), JImm(NativeInt(ScanTail))]);
  end;
  FJitSlowCount := 0;
  var GroupEnd := -1;
  var GroupDone: TJitLabel := -1;
  for var K := 0 to B.Count - 1 do
  begin
    if not JitCallsOnly and (K >= GroupEnd) and (K + 2 < B.Count) then
      GroupEnd := K + EmitTransferGroup(K, GroupDone);
    Stop[K] := J.NewLabel;
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
    if SelectPC and (K = B.Count - 1) then
      Continue; // the terminal BT/BF is emitted at the PC selection below
    {$ENDIF}
    if TOp(B.Insts[K].Kind) = oFSCHG then
    begin
      if FFastArcadeJIT then
        ExitMode := ExitMode xor ModeSZ
      else
        Direct := False;
    end;
    if not JitEmitOwn(B, K) then
    begin
      // FIPR/FTRV can only update FP registers and FPSCR status
      // bits. Traps still leave via Stop[K] before following any link.
      case TOp(B.Insts[K].Kind) of
        oFIPR:
          Direct := Direct and (FJitOps[Ord(oFIPR)] = @TSH4.OpFIPR);
        oFTRV:
          Direct := Direct and (FJitOps[Ord(oFTRV)] = @TSH4.OpFTRV);
      else
        Direct := False;
      end;
      J.CallAt(JMem(jrSelf, O.Ops + Integer(B.Insts[K].Kind) * SizeOf(Pointer)),
        [JSelf, JAddr(jrS2, K * SizeOf(TSH4Inst))]);
      J.BranchTest(jcNe, jw8, JT0, JT0, Stop[K]);
    end;
    if K + 1 = GroupEnd then
      J.Bind(GroupDone);
  end;
  Stop[B.Count] := J.NewLabel;
  J.Move(jw8, JT0, JMem(jrSelf, O.Fault));
  J.Move(jw8, JT1, JMem(jrSelf, O.Excepted));
  J.Alu(jaOr, jw32, JT0, JT1);
  J.BranchTest(jcNe, jw32, JT0, JT0, Stop[B.Count]);

  // The next PC into T0, as Execute's end.
  var Last: PSH4Inst := B.Insts + (B.Count - 1);
  var Jumped := J.NewLabel;
  var HaveNext := J.NewLabel;
  {$IF Defined(CPUARM64) and Defined(ANDROID)}
  if SelectPC then
  begin
    J.Move(jw32, JT0, JImm(Int64(Last.Imm)));
    J.Move(jw32, JT1, JImm(Int64(Cardinal(Last.Addr + 2))));
    J.Move(jw32, JT2, JMem(jrSelf, O.T));
    TSH4A64Emitter(J).D($7100015F); // cmp w10,#0
    if TOp(Last.Kind) = oBT then
      TSH4A64Emitter(J).D($1A891000) // csel w0,w0,w9,ne
    else
      TSH4A64Emitter(J).D($1A890000); // csel w0,w0,w9,eq
    J.Jump(HaveNext);
  end;
  {$ENDIF}
  J.BranchTest(jcNe, jw8, JMem(jrSelf, O.Jumped), JImm($FF), Jumped);
  if (Last.Flags and IFDelayed) <> 0 then
    J.Move(jw32, JT0, JImm(Int64(Cardinal(Last.Addr + 2))))
  else
  begin
    var Delay := J.NewLabel;
    J.BranchTest(jcNe, jw8, JMem(jrSelf, O.DelaySlot), JImm($FF), Delay);
    var Plain := Cardinal(Last.Addr + 2);
    if TOp(Last.Kind) in [oROTDIV, oDIVROT] then
      Plain := Cardinal(Last.Addr + (Last.Imm and $FFFF) * 4);
    J.Move(jw32, JT0, JImm(Int64(Plain)));
    J.Jump(HaveNext);
    J.Bind(Delay);
    J.Move(jw8, JMem(jrSelf, O.DelaySlot), JImm(0));
    var NoRTE := J.NewLabel;
    J.BranchTest(jcEq, jw8, JMem(jrSelf, O.RTEPending), JImm($FF), NoRTE);
    J.Call(@TSH4.JitRTE, [JSelf]);
    J.Move(jw32, JS3, JImm(1));
    J.Bind(NoRTE);
    J.Move(jw32, JT0, JMem(jrSelf, O.DelayTarget));
  end;
  J.Jump(HaveNext);
  J.Bind(Jumped);
  J.Move(jw32, JT0, JMem(jrSelf, O.JumpTarget));
  J.Bind(HaveNext);

  // RunBlocks after the block. A short backward branch: a wait-loop
  // candidate (where a probe would start, all of it left to RunBlocks:
  // JitStatusEnded). Then the PC, the counts and the next block.
  var Tail: Cardinal := B.PC + Cardinal(B.Words) * 2;
  var Writes := J.NewLabel;
  J.Branch(jcAboveEq, jw32, JT0, JImm(Int64(Tail)), Writes);
  J.Move(jw32, JT1, JImm(Int64(Tail)));
  J.Alu(jaSub, jw32, JT1, JT0);
  J.Branch(jcAbove, jw32, JT1, JImm(IdleReach), Writes);
  J.BranchTest(jcNe, jw32, JMem(jrSelf, O.IdlePhase), JImm(-1), Writes);
  var SameHead := J.NewLabel;
  J.Branch(jcEq, jw32, JT0, JMem(jrSelf, O.IdleHead), SameHead);
  J.Move(jw32, JMem(jrSelf, O.IdleHead), JT0);
  // A polling loop that calls a subroutine may have several backward
  // branches per iteration. A different head resets the usual hit count.
  // Occasionally nominate the outer conditional branch as well. This only
  // requests a probe; RunBlocks still verifies both complete iterations.
  var Branch := Last;
  if (B.Count > 1) and (TOp(B.Insts[B.Count - 2].Kind) in [oBFS, oBTS]) then
    Branch := B.Insts + (B.Count - 2);
  var Calls := False;
  if TOp(Branch.Kind) in [oBF, oBT, oBFS, oBTS] then
    for var I := 0 to 1 do
    begin
      var Target := B.Link[I];
      if (Target <> nil) and (Target.PC = Branch.Imm) and
        (TOp(Target.Insts[0].Kind) in [oJSR, oBSR, oBSRF]) then
        Calls := True;
    end;
  if Calls then
  begin
    var Reset := J.NewLabel;
    var Probe := J.NewLabel;
    J.BranchTest(jcEq, jw8, JMem(jrSelf, O.IdleSkipping), JImm($FF), Reset);
    J.Branch(jcEq, jw32, JT0, JMem(jrSelf, O.IdleRejected), Reset);
    var Hits := JMem(jrS0, NativeInt(@PSH4Block(nil).NestedHits));
    J.Alu(jaAdd, jw32, Hits, JImm(1));
    J.BranchTest(jcNe, jw32, Hits, JImm(7), Reset);
    J.Branch(jcEq, jw32, JT0, JMem(jrSelf, O.IdleSkipped), Probe);
    J.BranchTest(jcNe, jw32, Hits, JImm(127), Reset);
    J.Bind(Probe);
    J.Move(jw32, JMem(jrSelf, O.IdleHits), JImm(16));
    J.Move(jw32, JMem(jrCtx, O.CtxNext), JT0);
    J.Move(jw32, JT1, JImm(JitStatusEnded));
    J.JumpTo(FJitReturn);
    J.Bind(Reset);
  end;
  J.Move(jw32, JMem(jrSelf, O.IdleHits), JImm(0));
  J.Jump(Writes);
  J.Bind(SameHead);
  J.Move(jw32, JT2, JMem(jrSelf, O.IdleHits));
  J.Alu(jaAdd, jw32, JT2, JImm(1));
  var Maybe := J.NewLabel;
  var NoProbe := J.NewLabel;
  J.Branch(jcGe, jw32, JT2, JImm(16), Maybe);
  J.Branch(jcNe, jw32, JT0, JMem(jrSelf, O.IdleSkipped), NoProbe);
  J.Bind(Maybe);
  J.BranchTest(jcEq, jw8, JMem(jrSelf, O.IdleSkipping), JImm($FF), NoProbe);
  J.Branch(jcEq, jw32, JT0, JMem(jrSelf, O.IdleRejected), NoProbe);
  J.BranchTest(jcNe, jw8, JMem(jrSelf, O.DelaySlot), JImm($FF), NoProbe);
  J.Move(jw32, JMem(jrCtx, O.CtxNext), JT0);
  J.Move(jw32, JT1, JImm(JitStatusEnded));
  J.JumpTo(FJitReturn);
  J.Bind(NoProbe);
  J.Move(jw32, JMem(jrSelf, O.IdleHits), JT2);
  J.Bind(Writes);
  J.Move(jw32, JMem(jrSelf, O.PC), JT0);
  J.Alu(jaAdd, jw64, JMem(jrSelf, O.Instructions), JImm(B.Words));
  J.Move(jw64, JT1, JMem(jrSelf, O.NowPtr));
  J.Move(jw64, JT2, JMem(jrT1, 0));
  J.Alu(jaAdd, jw64, JT2, JImm(B.Words));
  J.Move(jw64, JMem(jrT1, 0), JT2);
  if B.Words <> B.Count then
    J.Move(jw32, JMem(jrSelf, O.FusedExtra), JImm(0));
  if Direct then
  begin
    var Full := J.NewLabel;
    J.BranchTest(jcNe, jw32, JS3, JS3, Full);
    J.Move(jw32, JT3, JImm(ExitMode));
    J.JumpTo(FJitDirect);
    J.Bind(Full);
  end;
  J.JumpTo(FJitChain);

  // The accesses the code did not make itself: by the handler, as any.
  for var X := 0 to FJitSlowCount - 1 do
  begin
    var K := FJitSlowStep[X];
    J.Bind(FJitSlowLabel[X]);
    // The PREF inline check has already identified a store queue.
    // A flush cannot change the CPU mode. Keep the fault exit at
    // this instruction, and the normal link/IRQ checks at block end.
    if FFastArcadeJIT and (TOp(B.Insts[K].Kind) = oPREF) and
      (FJitOps[Ord(oPREF)] = @TSH4.OpPREF) then
    begin
      J.Call(@TSH4.StoreQueueFlush, [JSelf, JMem(jrSelf, O.R + Integer(B.Insts[K].N) * 4)]);
      J.BranchTest(jcNe, jw8, JMem(jrSelf, O.Fault), JImm($FF), Stop[K]);
      J.Jump(FJitSlowBack[X]);
      Continue;
    end;
    if Direct then
      J.Move(jw32, JS3, JImm(1));
    J.CallAt(JMem(jrSelf, O.Ops + Integer(B.Insts[K].Kind) * SizeOf(Pointer)),
      [JSelf, JAddr(jrS2, K * SizeOf(TSH4Inst))]);
    J.BranchTest(jcNe, jw8, JT0, JT0, Stop[K]);
    J.Jump(FJitSlowBack[X]);
  end;

  for var K := 0 to B.Count do
  begin
    J.Bind(Stop[K]);
    J.Move(jw32, JT1, JImm(K shl 2 or JitStatusStopped));
    J.JumpTo(FJitReturn);
  end;
  J.ForgetLabels;
  J.Flush;
  B.Native := Code;
  Inc(FJitCompiled);
end;

{$IF Defined(CPUARM64) and Defined(ANDROID)}

// Fast arcade mode. The normal single-precision bank has its register
// pairs reversed. Keep that layout throughout the matrix multiply.
// x0 points to FR, with XF immediately following the 16 singles.
procedure EmitArcadeFloat(J: TJitAsm; Op: TOp; N, M: Cardinal);
begin
  var A := TSH4A64Emitter(J);
  case Op of
    oFRCHG:
      begin
        A.D($AD400400); // ldp q0,q1,[x0]
        A.D($AD410C02); // ldp q2,q3,[x0,#32]
        A.D($AD421404); // ldp q4,q5,[x0,#64]
        A.D($AD431C06); // ldp q6,q7,[x0,#96]
        A.D($AD001404); // stp q4,q5,[x0]
        A.D($AD011C06); // stp q6,q7,[x0,#32]
        A.D($AD020400); // stp q0,q1,[x0,#64]
        A.D($AD030C02); // stp q2,q3,[x0,#96]
      end;
    oFLOAT:
      begin
        A.D($1E220120); // scvtf s0,w9 (JT1)
        A.D($BD000000 or (N shl 10));
      end;
    oFTRC:
      begin
        A.D($BD400000 or (N shl 10));
        A.D($1E380000); // fcvtzs w0,s0
      end;
    oFTRV:
      begin
        A.D($3DC00000 or (N shl 8)); // ldr q0,[x0,#4*N]
        A.D($AD420801); // ldp q1,q2,[x0,#64]
        A.D($AD431003); // ldp q3,q4,[x0,#96]
        A.D($4FA09025); // fmul v5.4s,v1.4s,v0.s[1]
        A.D($4F809046); // fmul v6.4s,v2.4s,v0.s[0]
        A.D($4FA01865); // fmla v5.4s,v3.4s,v0.s[3]
        A.D($4F801886); // fmla v6.4s,v4.4s,v0.s[2]
        A.D($4E26D4A0); // fadd v0.4s,v5.4s,v6.4s
        A.D($3D800000 or (N shl 8)); // str q0,[x0,#4*N]
      end;
    oFIPR:
      begin
        A.D($3DC00000 or (N shl 8)); // ldr q0,[x0,#4*N]
        A.D($3DC00001 or (M shl 8)); // ldr q1,[x0,#4*M]
        A.D($6E21DC00); // fmul v0.4s,v0.4s,v1.4s
        A.D($6E20D400); // faddp v0.4s,v0.4s,v0.4s
        A.D($7E30D800); // faddp s0,v0.2s
        A.D($BD000800 or (N shl 10)); // str s0,[x0,#4*(N+2)]
      end;
  else
    A.D($BD400000 or (N shl 10)); // ldr s0,[x0,#4*N]
    A.D($BD400001 or (M shl 10)); // ldr s1,[x0,#4*M]
    case Op of
      oFCMPEQ, oFCMPGT:
        begin
          A.D($1E212000); // fcmp s0,s1
          if Op = oFCMPEQ then
            A.D($1A9F17E0) // cset w0,eq
          else
            A.D($1A9FD7E0); // cset w0,gt
          Exit;
        end;
      oFADD:
        A.D($1E212800); // fadd s0,s0,s1
        oFSUB:
        A.D($1E213800); // fsub s0,s0,s1
        oFMUL:
        A.D($1E210800); // fmul s0,s0,s1
        oFDIV:
        A.D($1E211800); // fdiv s0,s0,s1
        oFMAC:
        begin
          A.D($BD400402); // ldr s2,[x0,#4]
          A.D($1F020020); // fmadd s0,s1,s2,s0
        end;
    end;
    A.D($BD000000 or (N shl 10)); // str s0,[x0,#4*N]
  end;
end;
{$ENDIF}

function TSH4.JitEmitOwn(B: PSH4Block; K: Integer): Boolean;
var
  J: TJitAsm;
  O: TSH4JitOffsets;
  I: PSH4Inst;
  N, M: Integer;
  Back, SlowL: TJitLabel;

  function R(X: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, O.R + X * 4);
  end;

  function FR(X: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, O.FR + X * 4);
  end;

  function Field(Disp: Integer): TJitOp;
  begin
    Result := JMem(jrSelf, Disp);
  end;

  function Imm(V: Cardinal): TJitOp;
  begin
    Result := JImm(Int64(V));
  end;

  function Width(Size: Integer): TJitWidth;
  begin
    case Size of
      1:
        Result := jw8;
      4:
        Result := jw32;
    else
      Result := jw64;
    end;
  end;

  // A register pair (FMOVD's numbering: odd ones XD).
  function Pair(X: Integer): TJitOp;
  begin
    if (X and 1) = 0 then
      Result := JMem(jrSelf, O.FR + (X shr 1) * 8)
    else
      Result := JMem(jrSelf, O.XF + (X shr 1) * 8);
  end;

  // Register X's 64 bits with their halves swapped (SwapHalves).
  procedure SwapHalves(X: TJitReg);
  begin
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
    if FFastArcadeJIT and J.HasNormalSingle and (X in [jrT2, jrT4]) then
    begin
      if X = jrT2 then
        TSH4A64Emitter(J).D($93CA814A) // ror x10,x10,#32
      else
        TSH4A64Emitter(J).D($93CC818C); // ror x12,x12,#32
      Exit;
    end;
    {$ENDIF}
    J.Move(jw64, JT1, JReg(X));
    J.Shift(jsShl, jw64, X, 32);
    J.Shift(jsShr, jw64, jrT1, 32);
    J.Alu(jaOr, jw64, JReg(X), JT1);
  end;

  // Dst := Src (32 bits).
  procedure Copy(const Dst, Src: TJitOp);
  begin
    J.Move(jw32, JT0, Src);
    J.Move(jw32, Dst, JT0);
  end;

  // R[N] := R[N] Op Src.
  procedure Op(Alu: TJitAlu; const Src: TJitOp);
  begin
    J.Move(jw32, JT0, R(N));
    J.Alu(Alu, jw32, JT0, Src);
    J.Move(jw32, R(N), JT0);
  end;

  // T := Ord(A Cond Y) (A a register).
  procedure SetT(Cond: TJitCond; const A, Y: TJitOp);
  begin
    var L := J.NewLabel;
    J.Move(jw32, JT2, JImm(1));
    J.Branch(Cond, jw32, A, Y, L);
    J.Move(jw32, JT2, JImm(0));
    J.Bind(L);
    J.Move(jw32, Field(O.T), JT2);
  end;

  // T := Ord((A and Y) = 0).
  procedure SetTZero(const A, Y: TJitOp);
  begin
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
    if FFastArcadeJIT and J.HasNormalSingle then
    begin
      J.Move(jw32, JT1, Y);
      J.Move(jw32, JT0, A);
      TSH4A64Emitter(J).D($6A09001F); // tst w0,w9
      TSH4A64Emitter(J).D($1A9F17E0); // cset w0,eq
      J.Move(jw32, Field(O.T), JT0);
      Exit;
    end;
    {$ENDIF}
    var L := J.NewLabel;
    J.Move(jw32, JT2, JImm(1));
    J.BranchTest(jcEq, jw32, A, Y, L);
    J.Move(jw32, JT2, JImm(0));
    J.Bind(L);
    J.Move(jw32, Field(O.T), JT2);
  end;

  // The instruction's handler, out of line (JitEmitBlock), where the code
  // cannot make its access itself; back after the instruction.
  procedure UseSlow;
  begin
    SlowL := J.NewLabel;
    FJitSlowLabel[FJitSlowCount] := SlowL;
    FJitSlowBack[FJitSlowCount] := Back;
    FJitSlowStep[FJitSlowCount] := K;
    Inc(FJitSlowCount);
  end;

  // T2 := the Size bytes at T0 (MOV.W sign-extends into 32 bits).
  // Only for direct host memory accesses (FReadMap, else
  // TranslatedRead's page of FFastRead); else the handler.
  procedure Load(Size: Integer);
  begin
    UseSlow;
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
    if FFastArcadeJIT and J.HasNormalSingle then
    begin
      var A := TSH4A64Emitter(J);
      A.D($53107C09); // lsr w9,w0,#16
      A.D($F8697B49); // ldr x9,[x26,x9,lsl #3]
      A.D($12003C0A); // and w10,w0,#65535
      J.BranchTest(jcEq, jw64, JT1, JT1, SlowL);
      if Size > 1 then
        J.BranchTest(jcNe, jw32, JT0, JImm(Size - 1), SlowL);
      case Size of
        1:
          A.D($386A692A); // ldrb w10,[x9,x10]
          2:
          A.D($78EA692A); // ldrsh w10,[x9,x10]
          4:
          A.D($B86A692A); // ldr w10,[x9,x10]
          8:
          A.D($F86A692A); // ldr x10,[x9,x10]
      end;
      Exit;
    end;
    {$ENDIF}
    var Translated := J.NewLabel;
    var Have := J.NewLabel;
    J.Move(jw32, JT1, JT0);
    J.Shift(jsShr, jw32, jrT1, 16);
    J.Shift(jsShl, jw64, jrT1, 3);
    J.Alu(jaAdd, jw64, JT1, JSelf);
    J.Move(jw64, JT1, JMem(jrT1, O.ReadMap));
    J.BranchTest(jcEq, jw64, JT1, JT1, Translated);
    if Size > 1 then
      J.BranchTest(jcNe, jw32, JT0, JImm(Size - 1), SlowL);
    J.Move(jw32, JT2, JT0);
    J.Alu(jaAnd, jw32, JT2, JImm($FFFF));
    J.Alu(jaAdd, jw64, JT2, JT1);
    if Size = 2 then
      J.LoadSigned16(jrT2, JMem(jrT2, 0))
    else
      J.Move(Width(Size), JT2, JMem(jrT2, 0));
    J.Jump(Have);
    J.Bind(Translated);
    J.BranchTest(jcEq, jw64, Field(O.TLBChunks), JImm(-1), SlowL);
    J.Branch(jcAboveEq, jw32, JT0, Imm($80000000), SlowL);
    J.Move(jw64, JT1, Field(O.FastRead));
    J.BranchTest(jcEq, jw64, JT1, JT1, SlowL);
    J.Move(jw32, JT3, JT0);
    J.Shift(jsShr, jw32, jrT3, 12);
    J.Shift(jsShl, jw64, jrT3, 3);
    J.Alu(jaAdd, jw64, JT3, JT1);
    J.Move(jw64, JT1, JMem(jrT3, 0));
    J.BranchTest(jcEq, jw64, JT1, JT1, SlowL);
    if Size > 1 then
      J.BranchTest(jcNe, jw32, JT0, JImm(Size - 1), SlowL);
    J.Move(jw32, JT2, JT0);
    J.Alu(jaAnd, jw32, JT2, JImm($FFF));
    J.Alu(jaAdd, jw64, JT2, JT1);
    if Size = 2 then
      J.LoadSigned16(jrT2, JMem(jrT2, 0))
    else
      J.Move(Width(Size), JT2, JMem(jrT2, 0));
    J.Bind(Have);
  end;

  // The Size bytes of T4 to address T0 where Write8, Write16, Write32 or Write64
  // writes them
  // to host memory without more (no probe's journal; FWriteMap, else
  // TranslatedWrite's page of FFastWrite), with its write generation, or
  // as WriteMiss to a store queue (32 and 64 bits); else the handler.
  procedure Store(Size: Integer);
  begin
    UseSlow;
    var Translated := J.NewLabel;
    var Done := J.NewLabel;
    J.BranchTest(jcNe, jw8, Field(O.JournalOn), JImm($FF), SlowL);
    // P4 is never in the direct page map (PhysicalPage). Test the
    // store queues before the lookup, keeping journal and fault guards.
    if Size >= 4 then
    begin
      // The word of the queue at bit 5, index at bits 4..2: S.SQ's byte
      // offset is the address's bits 5..2.
      var NotQueue := J.NewLabel;
      J.Move(jw32, JT3, JT0);
      J.Shift(jsShr, jw32, jrT3, 26);
      J.Branch(jcNe, jw32, JT3, Imm($38), NotQueue);
      J.BranchTest(jcNe, jw8, Field(O.Lenient), JImm($FF), SlowL);
      J.BranchTest(jcNe, jw32, JT0, JImm(Size - 1), SlowL);
      J.Move(jw32, JT3, JT0);
      J.Alu(jaAnd, jw32, JT3, JImm($3C));
      J.Alu(jaAdd, jw64, JT3, JSelf);
      J.Move(Width(Size), JMem(jrT3, O.SQ), JT4);
      J.Alu(jaAdd, jw32, Field(O.SideEffects), JImm(1));
      J.Jump(Done);
      J.Bind(NotQueue);
    end;
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
    if FFastArcadeJIT and J.HasNormalSingle and (O.WriteMap = O.ReadMap + $80000) and
      (O.GenMap = O.ReadMap + $100000) then
    begin
      var A := TSH4A64Emitter(J);
      A.D($53107C09); // lsr w9,w0,#16
      A.D($8B090F49); // add x9,x26,x9,lsl #3
      A.D($9142012A); // add x10,x9,#128,lsl #12
      A.D($F940014A); // ldr x10,[x10]
      A.D($12003C0B); // and w11,w0,#65535
      J.BranchTest(jcEq, jw64, JT2, JT2, SlowL);
      if Size > 1 then
        J.BranchTest(jcNe, jw32, JT0, JImm(Size - 1), SlowL);
      case Size of
        1:
          A.D($382B694C); // strb w12,[x10,x11]
          2:
          A.D($782B694C); // strh w12,[x10,x11]
          4:
          A.D($B82B694C); // str w12,[x10,x11]
          8:
          A.D($F82B694C); // str x12,[x10,x11]
      end;
      A.D($9144012A); // add x10,x9,#256,lsl #12
      A.D($F940014A); // ldr x10,[x10]
      A.D($530C3C0B); // ubfx w11,w0,#12,#4
      A.D($B86B7949); // ldr w9,[x10,x11,lsl #2]
      A.D($11000529); // add w9,w9,#1
      A.D($B82B7949); // str w9,[x10,x11,lsl #2]
      J.Bind(Done);
      Exit;
    end;
    {$ENDIF}
    J.Move(jw32, JT1, JT0);
    J.Shift(jsShr, jw32, jrT1, 16);
    J.Shift(jsShl, jw64, jrT1, 3);
    J.Alu(jaAdd, jw64, JT1, JSelf);
    J.Move(jw64, JT2, JMem(jrT1, O.WriteMap));
    J.BranchTest(jcEq, jw64, JT2, JT2, Translated);
    if Size > 1 then
      J.BranchTest(jcNe, jw32, JT0, JImm(Size - 1), SlowL);
    J.Move(jw32, JT3, JT0);
    J.Alu(jaAnd, jw32, JT3, JImm($FFFF));
    J.Alu(jaAdd, jw64, JT3, JT2);
    if Size = 2 then
      J.StoreNative16(JMem(jrT3, 0), jrT4)
    else
      J.Move(Width(Size), JMem(jrT3, 0), JT4);
    J.Move(jw64, JT2, JMem(jrT1, O.GenMap));
    J.Move(jw32, JT3, JT0);
    J.Shift(jsShr, jw32, jrT3, 12);
    J.Alu(jaAnd, jw32, JT3, JImm(15));
    J.Shift(jsShl, jw64, jrT3, 2);
    J.Alu(jaAdd, jw64, JT3, JT2);
    J.Alu(jaAdd, jw32, JMem(jrT3, 0), JImm(1));
    J.Jump(Done);
    J.Bind(Translated);
    J.BranchTest(jcEq, jw64, Field(O.TLBChunks), JImm(-1), SlowL);
    J.Branch(jcAboveEq, jw32, JT0, Imm($80000000), SlowL);
    J.Move(jw64, JT1, Field(O.FastWrite));
    J.BranchTest(jcEq, jw64, JT1, JT1, SlowL);
    J.Move(jw32, JT3, JT0);
    J.Shift(jsShr, jw32, jrT3, 12);
    J.Shift(jsShl, jw64, jrT3, 3);
    J.Alu(jaAdd, jw64, JT3, JT1);
    J.Move(jw64, JT1, JMem(jrT3, 0));
    J.BranchTest(jcEq, jw64, JT1, JT1, SlowL);
    J.Move(jw64, JT2, JMem(jrT1, O.PWrite));
    J.BranchTest(jcEq, jw64, JT2, JT2, SlowL);
    if Size > 1 then
      J.BranchTest(jcNe, jw32, JT0, JImm(Size - 1), SlowL);
    J.Move(jw32, JT3, JT0);
    J.Alu(jaAnd, jw32, JT3, JImm($FFF));
    J.Alu(jaAdd, jw64, JT3, JT2);
    if Size = 2 then
      J.StoreNative16(JMem(jrT3, 0), jrT4)
    else
      J.Move(Width(Size), JMem(jrT3, 0), JT4);
    J.Move(jw64, JT2, JMem(jrT1, O.PGen));
    J.Alu(jaAdd, jw32, JMem(jrT2, 0), JImm(1));
    J.Bind(Done);
  end;

  // T0 := Base + Offset (a register or a constant).
  procedure Address(const Base, Offset: TJitOp);
  begin
    J.Move(jw32, JT0, Base);
    J.Alu(jaAdd, jw32, JT0, Offset);
  end;

  procedure SignExtend8;
  begin
    J.Shift(jsShl, jw32, jrT2, 24);
    J.Shift(jsSar, jw32, jrT2, 24);
  end;

  procedure delayed;
  begin
    J.Move(jw8, Field(O.DelaySlot), JImm(1));
  end;

begin
  // Instruction K of B written out as its handler does it (False: not one of
  // these; its handler is called). Its handler must be the one SH4Ops has
  // for it; memory instructions make the accesses that need nothing more
  // than host memory themselves, the handler (out of line) any other.
  J := FJit;
  O := JitOff;
  I := B.Insts + K;
  N := I.N;
  M := I.M;
  var Expected: Pointer := nil;
  case TOp(I.Kind) of
    oNOP, oOCB:
      Expected := @TSH4.OpNOP;
    oMOV:
      Expected := @TSH4.OpMOV;
    oMOVI:
      Expected := @TSH4.OpMOVI;
    oMOVA:
      Expected := @TSH4.OpMOVA;
    oADD:
      Expected := @TSH4.OpADD;
    oADDI:
      Expected := @TSH4.OpADDI;
    oSUB:
      Expected := @TSH4.OpSUB;
    oAND:
      Expected := @TSH4.OpAND;
    oOR:
      Expected := @TSH4.OpOR;
    oXOR:
      Expected := @TSH4.OpXOR;
    oANDI:
      Expected := @TSH4.OpANDI;
    oORI:
      Expected := @TSH4.OpORI;
    oXORI:
      Expected := @TSH4.OpXORI;
    oNOT:
      Expected := @TSH4.OpNOT;
    oNEG:
      Expected := @TSH4.OpNEG;
    oEXTUB:
      Expected := @TSH4.OpEXTUB;
    oEXTUW:
      Expected := @TSH4.OpEXTUW;
    oEXTSB:
      Expected := @TSH4.OpEXTSB;
    oEXTSW:
      Expected := @TSH4.OpEXTSW;
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
      oSHAD:
      if FFastArcadeJIT and J.HasNormalSingle then
        Expected := @TSH4.OpSHAD;
    oSHLD:
      if FFastArcadeJIT and J.HasNormalSingle then
        Expected := @TSH4.OpSHLD;
    {$ENDIF}
        oSHLL2:
      Expected := @TSH4.OpSHLL2;
    oSHLL8:
      Expected := @TSH4.OpSHLL8;
    oSHLL16:
      Expected := @TSH4.OpSHLL16;
    oSHLR2:
      Expected := @TSH4.OpSHLR2;
    oSHLR8:
      Expected := @TSH4.OpSHLR8;
    oSHLR16:
      Expected := @TSH4.OpSHLR16;
    oSHAL, oSHLL:
      Expected := @TSH4.OpSHAL;
    oSHAR:
      Expected := @TSH4.OpSHAR;
    oSHLR:
      Expected := @TSH4.OpSHLR;
    oROTL:
      Expected := @TSH4.OpROTL;
    oROTR:
      Expected := @TSH4.OpROTR;
    oROTCL:
      Expected := @TSH4.OpROTCL;
    oROTCR:
      Expected := @TSH4.OpROTCR;
    oMOVT:
      Expected := @TSH4.OpMOVT;
    oCLRT:
      Expected := @TSH4.OpCLRT;
    oSETT:
      Expected := @TSH4.OpSETT;
    oDT:
      Expected := @TSH4.OpDT;
    oTST:
      Expected := @TSH4.OpTST;
    oTSTI:
      Expected := @TSH4.OpTSTI;
    oCMPEQ:
      Expected := @TSH4.OpCMPEQ;
    oCMPHS:
      Expected := @TSH4.OpCMPHS;
    oCMPHI:
      Expected := @TSH4.OpCMPHI;
    oCMPGE:
      Expected := @TSH4.OpCMPGE;
    oCMPGT:
      Expected := @TSH4.OpCMPGT;
    oCMPEQI:
      Expected := @TSH4.OpCMPEQI;
    oCMPPZ:
      Expected := @TSH4.OpCMPPZ;
    oCMPPL:
      Expected := @TSH4.OpCMPPL;
    oSWAPW:
      Expected := @TSH4.OpSWAPW;
    oXTRCT:
      Expected := @TSH4.OpXTRCT;
    oBT:
      Expected := @TSH4.OpBT;
    oBF:
      Expected := @TSH4.OpBF;
    oBTS:
      Expected := @TSH4.OpBTS;
    oBFS:
      Expected := @TSH4.OpBFS;
    oBRA:
      Expected := @TSH4.OpBRA;
    oBSR:
      Expected := @TSH4.OpBSR;
    oBRAF:
      Expected := @TSH4.OpBRAF;
    oBSRF:
      Expected := @TSH4.OpBSRF;
    oJMP:
      Expected := @TSH4.OpJMP;
    oJSR:
      Expected := @TSH4.OpJSR;
    oRTS:
      Expected := @TSH4.OpRTS;
    oLDSPR:
      Expected := @TSH4.OpLDSPR;
    oSTSPR:
      Expected := @TSH4.OpSTSPR;
    oLDSMACL:
      Expected := @TSH4.OpLDSMACL;
    oSTSMACL:
      Expected := @TSH4.OpSTSMACL;
    oLDSMACH:
      Expected := @TSH4.OpLDSMACH;
    oSTSMACH:
      Expected := @TSH4.OpSTSMACH;
    oLDCGBR:
      Expected := @TSH4.OpLDCGBR;
    oSTCGBR:
      Expected := @TSH4.OpSTCGBR;
    oLDSFPUL:
      Expected := @TSH4.OpLDSFPUL;
    oSTSFPUL:
      Expected := @TSH4.OpSTSFPUL;
    oFLDS:
      Expected := @TSH4.OpFLDS;
    oFSTS:
      Expected := @TSH4.OpFSTS;
    oFLDI0:
      Expected := @TSH4.OpFLDI0;
    oFLDI1:
      Expected := @TSH4.OpFLDI1;
    oFMOV:
      Expected := @TSH4.OpFMOV;
    oMOVWL:
      Expected := @TSH4.OpMOVWL;
    oMOVWL4:
      Expected := @TSH4.OpMOVWL4;
    oMOVWL0:
      Expected := @TSH4.OpMOVWL0;
    oMOVWLG:
      Expected := @TSH4.OpMOVWLG;
    oMOVWPC:
      Expected := @TSH4.OpMOVWPC;
    oMOVWP:
      Expected := @TSH4.OpMOVWP;
    oMOVWS:
      Expected := @TSH4.OpMOVWS;
    oMOVWS4:
      Expected := @TSH4.OpMOVWS4;
    oMOVWS0:
      Expected := @TSH4.OpMOVWS0;
    oMOVWSG:
      Expected := @TSH4.OpMOVWSG;
    oMOVWM:
      Expected := @TSH4.OpMOVWM;
    oMOVLL:
      Expected := @TSH4.OpMOVLL;
    oMOVLL4:
      Expected := @TSH4.OpMOVLL4;
    oMOVLL0:
      Expected := @TSH4.OpMOVLL0;
    oMOVLLG:
      Expected := @TSH4.OpMOVLLG;
    oMOVLPC:
      Expected := @TSH4.OpMOVLPC;
    oMOVLP:
      Expected := @TSH4.OpMOVLP;
    oFMOVLD:
      Expected := @TSH4.OpFMOVLD;
    oFMOVLD0:
      Expected := @TSH4.OpFMOVLD0;
    oFMOVLDP:
      Expected := @TSH4.OpFMOVLDP;
    oMOVBL:
      Expected := @TSH4.OpMOVBL;
    oMOVBL4:
      Expected := @TSH4.OpMOVBL4;
    oMOVBL0:
      Expected := @TSH4.OpMOVBL0;
    oMOVBLG:
      Expected := @TSH4.OpMOVBLG;
    oMOVBP:
      Expected := @TSH4.OpMOVBP;
    oMOVLS:
      Expected := @TSH4.OpMOVLS;
    oMOVLS4:
      Expected := @TSH4.OpMOVLS4;
    oMOVLS0:
      Expected := @TSH4.OpMOVLS0;
    oMOVLSG:
      Expected := @TSH4.OpMOVLSG;
    oMOVLM:
      Expected := @TSH4.OpMOVLM;
    oFMOVST:
      Expected := @TSH4.OpFMOVST;
    oFMOVST0:
      Expected := @TSH4.OpFMOVST0;
    oFMOVSTM:
      Expected := @TSH4.OpFMOVSTM;
    oMOVBS:
      Expected := @TSH4.OpMOVBS;
    oMOVBS4:
      Expected := @TSH4.OpMOVBS4;
    oMOVBS0:
      Expected := @TSH4.OpMOVBS0;
    oMOVBSG:
      Expected := @TSH4.OpMOVBSG;
    oMOVBM:
      Expected := @TSH4.OpMOVBM;
    oMOVCAL:
      Expected := @TSH4.OpMOVCAL;
    oFNEG:
      if FFastArcadeJIT then
        Expected := @TSH4.OpFNEG;
    oFABS:
      if FFastArcadeJIT then
        Expected := @TSH4.OpFABS;
    oPREF:
      Expected := @TSH4.OpPREF;
    oFSCHG:
      Expected := @TSH4.OpFSCHG;
    oFMOVD:
      Expected := @TSH4.OpFMOVD;
    oFMOVDLD, oFMOVDLD0, oFMOVDLDP:
      Expected := @TSH4.OpFMOVDLD;
    oFMOVDST, oFMOVDST0, oFMOVDSTM:
      Expected := @TSH4.OpFMOVDST;
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
      oFRCHG:
      if FFastArcadeJIT and J.HasNormalSingle and (O.XF = O.FR + 64) then
        Expected := @TSH4.OpFRCHG;
    oFTRV, oFIPR:
      if FFastArcadeJIT and J.HasNormalSingle and (O.XF = O.FR + 64) and ((B.Mode and ModePR) = 0) then
        if TOp(I.Kind) = oFTRV then
          Expected := @TSH4.OpFTRV
        else
          Expected := @TSH4.OpFIPR;
    oFADD, oFSUB, oFMUL, oFDIV, oFMAC, oFCMPEQ, oFCMPGT, oFLOAT, oFTRC:
      if J.HasNormalSingle then
        case TOp(I.Kind) of
          oFCMPEQ:
            Expected := @TSH4.OpFCMPEQChecked;
          oFCMPGT:
            Expected := @TSH4.OpFCMPGTChecked;
          oFMAC:
            Expected := @TSH4.OpFMACChecked;
          oFADD:
            Expected := @TSH4.OpFADDChecked;
          oFSUB:
            Expected := @TSH4.OpFSUBChecked;
          oFMUL:
            Expected := @TSH4.OpFMULChecked;
          oFDIV:
            Expected := @TSH4.OpFDIVChecked;
          oFLOAT:
            Expected := @TSH4.OpFLOATChecked;
          oFTRC:
            Expected := @TSH4.OpFTRCChecked;
        end;
    {$ENDIF}
        oSTSMPR, oSTSMMACL, oSTSMMACH, oSTCMGBR, oSTSMFPUL, oSTCMBANK, oSTCMSSR, oSTCMSPC:
      Expected := @TSH4.OpSTCMSR;
    oLDSMPR, oLDSMMACL, oLDSMMACH, oLDCMGBR, oLDSMFPUL, oLDCMBANK, oLDCMSSR, oLDCMSPC:
      Expected := @TSH4.OpLDCMSR;
  end;
  if (Expected = nil) or (FJitOps[I.Kind] <> Expected) or JitCallsOnly then
    Exit(False);
  Result := True;
  Back := J.NewLabel;
  SlowL := -1;
  case TOp(I.Kind) of
    oNOP, oOCB:
      ;
    oMOV:
      Copy(R(N), R(M));
    oMOVI:
      J.Move(jw32, R(N), Imm(I.Imm));
    oMOVA:
      J.Move(jw32, R(0), Imm(I.Imm));
    oADD:
      Op(jaAdd, R(M));
    oADDI:
      J.Alu(jaAdd, jw32, R(N), Imm(I.Imm));
    oSUB:
      Op(jaSub, R(M));
    oAND:
      Op(jaAnd, R(M));
    oOR:
      Op(jaOr, R(M));
    oXOR:
      Op(jaXor, R(M));
    oANDI:
      J.Alu(jaAnd, jw32, R(0), Imm(I.Imm));
    oORI:
      J.Alu(jaOr, jw32, R(0), Imm(I.Imm));
    oXORI:
      J.Alu(jaXor, jw32, R(0), Imm(I.Imm));
    oNOT:
      begin
        J.Move(jw32, JT0, R(M));
        J.Alu(jaXor, jw32, JT0, JImm(-1));
        J.Move(jw32, R(N), JT0);
      end;
    oNEG:
      begin
        J.Move(jw32, JT0, JImm(0));
        J.Alu(jaSub, jw32, JT0, R(M));
        J.Move(jw32, R(N), JT0);
      end;
    oEXTUB, oEXTUW:
      begin
        J.Move(jw32, JT0, R(M));
        if TOp(I.Kind) = oEXTUB then
          J.Alu(jaAnd, jw32, JT0, JImm($FF))
        else
          J.Alu(jaAnd, jw32, JT0, JImm($FFFF));
        J.Move(jw32, R(N), JT0);
      end;
    oEXTSB, oEXTSW:
      begin
        var Bits := 24;
        if TOp(I.Kind) = oEXTSW then
          Bits := 16;
        J.Move(jw32, JT0, R(M));
        J.Shift(jsShl, jw32, jrT0, Bits);
        J.Shift(jsSar, jw32, jrT0, Bits);
        J.Move(jw32, R(N), JT0);
      end;
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
      oSHAD, oSHLD:
      begin
        // Negative counts shift right by 1..32. Split off the final
        // bit so a multiple of 32 never wraps to a zero-bit shift.
        var A := TSH4A64Emitter(J);
        J.Move(jw32, JT0, R(N));
        J.Move(jw32, JT1, R(M));
        A.D($1AC9200A); // lslv w10,w0,w9
        A.D($7100013F); // cmp w9,#0
        A.D($2A2903E9); // mvn w9,w9
        if TOp(I.Kind) = oSHAD then
        begin
          A.D($1AC92800); // asrv w0,w0,w9
          A.D($13017C00); // asr w0,w0,#1
        end
        else
        begin
          A.D($1AC92400); // lsrv w0,w0,w9
          A.D($53017C00); // lsr w0,w0,#1
        end;
        A.D($1A80A140); // csel w0,w10,w0,ge
        J.Move(jw32, R(N), JT0);
      end;
    {$ENDIF}
      oSHLL2, oSHLL8, oSHLL16, oSHLR2, oSHLR8, oSHLR16:
      begin
        J.Move(jw32, JT0, R(N));
        case TOp(I.Kind) of
          oSHLL2:
            J.Shift(jsShl, jw32, jrT0, 2);
          oSHLL8:
            J.Shift(jsShl, jw32, jrT0, 8);
          oSHLL16:
            J.Shift(jsShl, jw32, jrT0, 16);
          oSHLR2:
            J.Shift(jsShr, jw32, jrT0, 2);
          oSHLR8:
            J.Shift(jsShr, jw32, jrT0, 8);
        else
          J.Shift(jsShr, jw32, jrT0, 16);
        end;
        J.Move(jw32, R(N), JT0);
      end;
    oSHAL, oSHLL, oROTL:
      begin
        J.Move(jw32, JT0, R(N));
        J.Move(jw32, JT1, JT0);
        J.Shift(jsShr, jw32, jrT1, 31);
        J.Move(jw32, Field(O.T), JT1);
        J.Shift(jsShl, jw32, jrT0, 1);
        if TOp(I.Kind) = oROTL then
          J.Alu(jaOr, jw32, JT0, JT1);
        J.Move(jw32, R(N), JT0);
      end;
    oSHAR, oSHLR, oROTR:
      begin
        J.Move(jw32, JT0, R(N));
        J.Move(jw32, JT1, JT0);
        J.Alu(jaAnd, jw32, JT1, JImm(1));
        J.Move(jw32, Field(O.T), JT1);
        if TOp(I.Kind) = oSHAR then
          J.Shift(jsSar, jw32, jrT0, 1)
        else
          J.Shift(jsShr, jw32, jrT0, 1);
        if TOp(I.Kind) = oROTR then
        begin
          J.Shift(jsShl, jw32, jrT1, 31);
          J.Alu(jaOr, jw32, JT0, JT1);
        end;
        J.Move(jw32, R(N), JT0);
      end;
    oROTCL, oROTCR:
      begin
        J.Move(jw32, JT0, R(N));
        J.Move(jw32, JT1, Field(O.T));
        J.Move(jw32, JT2, JT0);
        if TOp(I.Kind) = oROTCL then
        begin
          J.Shift(jsShr, jw32, jrT2, 31);
          J.Shift(jsShl, jw32, jrT0, 1);
        end
        else
        begin
          J.Alu(jaAnd, jw32, JT2, JImm(1));
          J.Shift(jsShr, jw32, jrT0, 1);
          J.Shift(jsShl, jw32, jrT1, 31);
        end;
        J.Alu(jaOr, jw32, JT0, JT1);
        J.Move(jw32, R(N), JT0);
        J.Move(jw32, Field(O.T), JT2);
      end;
    oMOVT:
      Copy(R(N), Field(O.T));
    oCLRT:
      J.Move(jw32, Field(O.T), JImm(0));
    oSETT:
      J.Move(jw32, Field(O.T), JImm(1));
    oDT:
      begin
        J.Move(jw32, JT0, R(N));
        J.Alu(jaSub, jw32, JT0, JImm(1));
        J.Move(jw32, R(N), JT0);
        SetTZero(JT0, JT0);
      end;
    oTST:
      begin
        J.Move(jw32, JT0, R(N));
        J.Move(jw32, JT1, R(M));
        SetTZero(JT0, JT1);
      end;
    oTSTI:
      begin
        J.Move(jw32, JT0, R(0));
        SetTZero(JT0, Imm(I.Imm));
      end;
    oCMPEQ, oCMPHS, oCMPHI, oCMPGE, oCMPGT:
      begin
        J.Move(jw32, JT0, R(N));
        case TOp(I.Kind) of
          oCMPEQ:
            SetT(jcEq, JT0, R(M));
          oCMPHS:
            SetT(jcAboveEq, JT0, R(M));
          oCMPHI:
            SetT(jcAbove, JT0, R(M));
          oCMPGE:
            SetT(jcGe, JT0, R(M));
        else
          SetT(jcGt, JT0, R(M));
        end;
      end;
    oCMPEQI:
      begin
        J.Move(jw32, JT0, R(0));
        SetT(jcEq, JT0, Imm(I.Imm));
      end;
    oCMPPZ, oCMPPL:
      begin
        J.Move(jw32, JT0, R(N));
        if TOp(I.Kind) = oCMPPZ then
          SetT(jcGe, JT0, JImm(0))
        else
          SetT(jcGt, JT0, JImm(0));
      end;
    oSWAPW:
      begin
        J.Move(jw32, JT0, R(M));
        J.Move(jw32, JT1, JT0);
        J.Shift(jsShl, jw32, jrT0, 16);
        J.Shift(jsShr, jw32, jrT1, 16);
        J.Alu(jaOr, jw32, JT0, JT1);
        J.Move(jw32, R(N), JT0);
      end;
    oXTRCT:
      begin
        J.Move(jw32, JT0, R(N));
        J.Shift(jsShr, jw32, jrT0, 16);
        J.Move(jw32, JT1, R(M));
        J.Shift(jsShl, jw32, jrT1, 16);
        J.Alu(jaOr, jw32, JT0, JT1);
        J.Move(jw32, R(N), JT0);
      end;
    oBT, oBF:
      begin
        var Skip := J.NewLabel;
        if TOp(I.Kind) = oBT then
          J.BranchTest(jcEq, jw32, Field(O.T), JImm(-1), Skip)
        else
          J.BranchTest(jcNe, jw32, Field(O.T), JImm(-1), Skip);
        J.Move(jw8, Field(O.Jumped), JImm(1));
        J.Move(jw32, Field(O.JumpTarget), Imm(I.Imm));
        J.Bind(Skip);
      end;
    oBTS, oBFS:
      begin
        delayed;
        var Other := J.NewLabel;
        J.Move(jw32, JT0, Imm(I.Addr + 4));
        if TOp(I.Kind) = oBTS then
          J.BranchTest(jcEq, jw32, Field(O.T), JImm(-1), Other)
        else
          J.BranchTest(jcNe, jw32, Field(O.T), JImm(-1), Other);
        J.Move(jw32, JT0, Imm(I.Imm));
        J.Bind(Other);
        J.Move(jw32, Field(O.DelayTarget), JT0);
      end;
    oBRA, oBSR:
      begin
        if TOp(I.Kind) = oBSR then
          J.Move(jw32, Field(O.PR), Imm(I.Addr + 4));
        delayed;
        J.Move(jw32, Field(O.DelayTarget), Imm(I.Imm));
      end;
    oBRAF, oBSRF:
      begin
        delayed;
        J.Move(jw32, JT0, R(N));
        J.Alu(jaAdd, jw32, JT0, Imm(I.Addr + 4));
        J.Move(jw32, Field(O.DelayTarget), JT0);
        if TOp(I.Kind) = oBSRF then
          J.Move(jw32, Field(O.PR), Imm(I.Addr + 4));
      end;
    oJMP, oJSR:
      begin
        delayed;
        Copy(Field(O.DelayTarget), R(N));
        if TOp(I.Kind) = oJSR then
          J.Move(jw32, Field(O.PR), Imm(I.Addr + 4));
      end;
    oRTS:
      begin
        delayed;
        Copy(Field(O.DelayTarget), Field(O.PR));
      end;
    oLDSPR:
      Copy(Field(O.PR), R(N));
    oSTSPR:
      Copy(R(N), Field(O.PR));
    oLDSMACL:
      Copy(Field(O.MACL), R(N));
    oSTSMACL:
      Copy(R(N), Field(O.MACL));
    oLDSMACH:
      Copy(Field(O.MACH), R(N));
    oSTSMACH:
      Copy(R(N), Field(O.MACH));
    oLDCGBR:
      Copy(Field(O.GBR), R(N));
    oSTCGBR:
      Copy(R(N), Field(O.GBR));
    oLDSFPUL:
      Copy(Field(O.FPUL), R(N));
    oSTSFPUL:
      Copy(R(N), Field(O.FPUL));
    {$IF Defined(CPUARM64) and Defined(ANDROID)}
      oFRCHG:
      begin
        J.Move(jw64, JT0, JAddr(jrSelf, O.FR));
        EmitArcadeFloat(J, oFRCHG, 0, 0);
        J.Alu(jaXor, jw32, Field(O.FPSCR), JImm(FPSCRFR));
      end;
    oFIPR, oFTRV, oFADD, oFSUB, oFMUL, oFDIV, oFMAC, oFCMPEQ, oFCMPGT, oFLOAT, oFTRC:
      begin
        UseSlow;
        var Status := Field(NativeInt(@TSH4(nil).S.FPSCR));
        J.Move(jw32, JT2, Status);
        J.BranchTest(jcNe, jw32, JT2, JImm($F80), SlowL);
        if FFastArcadeJIT then
        begin
          // Keep the full handler when exceptions are enabled. Otherwise
          // use host rounding and omit scalar FPSCR cause/flag updates.
          J.Move(jw64, JT0, JAddr(jrSelf, O.FR));
          if TOp(I.Kind) = oFLOAT then
            J.Move(jw32, JT1, Field(O.FPUL));
          EmitArcadeFloat(J, TOp(I.Kind), N, M);
          case TOp(I.Kind) of
            oFCMPEQ, oFCMPGT:
              J.Move(jw32, Field(O.T), JT0);
            oFTRC:
              J.Move(jw32, Field(O.FPUL), JT0);
          end;
          if TOp(I.Kind) in [oFTRV, oFIPR] then
          begin
            J.Alu(jaAnd, jw32, JT2, Imm($FFFC0FFF));
            J.Alu(jaOr, jw32, JT2, Imm($1004));
            J.Move(jw32, Status, JT2);
          end;
          J.Bind(Back);
          Exit(True);
        end;
        if TOp(I.Kind) in [oFLOAT, oFTRC] then
        begin
          if TOp(I.Kind) = oFLOAT then
            J.Move(jw32, JT0, Field(O.FPUL))
          else
            J.Move(jw32, JT0, FR(N));
          J.ConvertSingle32(TOp(I.Kind) = oFLOAT, SlowL);
        end
        else
        begin
          J.Move(jw32, JT0, FR(N));
          J.Move(jw32, JT1, FR(M));
          case TOp(I.Kind) of
            oFCMPEQ, oFCMPGT:
              J.CompareSingle(TOp(I.Kind) = oFCMPGT, SlowL);
            oFMAC:
              begin
                J.Move(jw32, JT3, FR(1));
                J.AccumulateSingle(SlowL);
              end;
            oFADD:
              J.NormalSingle(jdAdd, SlowL);
            oFSUB:
              J.NormalSingle(jdSub, SlowL);
            oFMUL:
              J.NormalSingle(jdMul, SlowL);
            oFDIV:
              J.NormalSingle(jdDiv, SlowL);
          end;
        end;
        // As in FinishChecked, replace Cause and accumulate Flag.
        if TOp(I.Kind) in [oFCMPEQ, oFCMPGT] then
        begin
          J.Move(jw32, Field(O.T), JT0);
          J.Move(jw32, JT1, JImm(0));
        end
        else if TOp(I.Kind) = oFTRC then
          J.Move(jw32, Field(O.FPUL), JT0)
        else
          J.Move(jw32, FR(N), JT0);
        J.Alu(jaAnd, jw32, JT2, Imm($FFFC0FFF));
        J.Shift(jsShl, jw32, jrT1, 2);
        J.Alu(jaOr, jw32, JT2, JT1);
        J.Shift(jsShl, jw32, jrT1, 10);
        J.Alu(jaOr, jw32, JT2, JT1);
        J.Move(jw32, Status, JT2);
      end;
    {$ENDIF}
      oFLDS:
      Copy(Field(O.FPUL), FR(N));
    oFSTS:
      Copy(FR(N), Field(O.FPUL));
    oFLDI0:
      J.Move(jw32, FR(N), JImm(0));
    oFLDI1:
      J.Move(jw32, FR(N), JImm($3F800000));
    oFMOV:
      Copy(FR(N), FR(M));
    oMOVLL, oMOVLL4, oMOVLL0, oMOVLLG, oMOVLPC, oMOVLP, oFMOVLD, oFMOVLD0, oFMOVLDP:
      begin
        case TOp(I.Kind) of
          oMOVLL4:
            Address(R(M), Imm(I.Imm));
          oMOVLL0, oFMOVLD0:
            Address(R(M), R(0));
          oMOVLLG:
            Address(Field(O.GBR), Imm(I.Imm));
          oMOVLPC:
            J.Move(jw32, JT0, Imm(I.Imm));
        else
          J.Move(jw32, JT0, R(M));
        end;
        Load(4);
        case TOp(I.Kind) of
          oMOVLLG:
            J.Move(jw32, R(0), JT2);
          oMOVLP:
            begin
              if N <> M then
                J.Alu(jaAdd, jw32, R(M), JImm(4));
              J.Move(jw32, R(N), JT2);
            end;
          oFMOVLD, oFMOVLD0:
            J.Move(jw32, FR(N), JT2);
          oFMOVLDP:
            begin
              J.Alu(jaAdd, jw32, R(M), JImm(4));
              J.Move(jw32, FR(N), JT2);
            end;
        else
          J.Move(jw32, R(N), JT2);
        end;
      end;
    oMOVBL, oMOVBL4, oMOVBL0, oMOVBLG, oMOVBP, oMOVWL, oMOVWL4, oMOVWL0, oMOVWLG, oMOVWP, oMOVWPC:
      begin
        case TOp(I.Kind) of
          oMOVWPC:
            J.Move(jw32, JT0, Imm(I.Imm));
          oMOVBL4, oMOVWL4:
            Address(R(M), Imm(I.Imm));
          oMOVBL0, oMOVWL0:
            Address(R(M), R(0));
          oMOVBLG, oMOVWLG:
            Address(Field(O.GBR), Imm(I.Imm));
        else
          J.Move(jw32, JT0, R(M));
        end;
        if TOp(I.Kind) in [oMOVWL, oMOVWL4, oMOVWL0, oMOVWLG, oMOVWP, oMOVWPC] then
        begin
          Load(2);
          if (TOp(I.Kind) = oMOVWP) and (N <> M) then
            J.Alu(jaAdd, jw32, R(M), JImm(2));
        end
        else
        begin
          Load(1);
          if (TOp(I.Kind) = oMOVBP) and (N <> M) then
            J.Alu(jaAdd, jw32, R(M), JImm(1));
          SignExtend8;
        end;
        if TOp(I.Kind) in [oMOVBL4, oMOVBLG, oMOVWL4, oMOVWLG] then
          J.Move(jw32, R(0), JT2)
        else
          J.Move(jw32, R(N), JT2);
      end;
    oMOVCAL:
      begin
        J.Move(jw32, JT0, R(N));
        J.Move(jw32, JT4, R(0));
        Store(4);
      end;
    oMOVLS, oMOVLS4, oMOVLS0, oMOVLSG, oMOVLM, oFMOVST, oFMOVST0, oFMOVSTM, oMOVWS, oMOVWS4, oMOVWS0, oMOVWSG, oMOVWM, oMOVBS, oMOVBS4, oMOVBS0, oMOVBSG, oMOVBM:
      begin
        case TOp(I.Kind) of
          oMOVLS4:
            Address(R(N), Imm(I.Imm));
          oMOVLS0, oFMOVST0, oMOVBS0, oMOVWS0:
            Address(R(N), R(0));
          oMOVLSG, oMOVBSG, oMOVWSG:
            Address(Field(O.GBR), Imm(I.Imm));
          oMOVLM, oFMOVSTM:
            Address(R(N), JImm(-4));
          oMOVWM:
            Address(R(N), JImm(-2));
          oMOVBM:
            Address(R(N), JImm(-1));
          oMOVBS4, oMOVWS4:
            Address(R(M), Imm(I.Imm));
        else
          J.Move(jw32, JT0, R(N));
        end;
        case TOp(I.Kind) of
          oMOVLSG, oMOVBSG, oMOVWSG, oMOVBS4, oMOVWS4:
            J.Move(jw32, JT4, R(0));
          oFMOVST, oFMOVST0, oFMOVSTM:
            J.Move(jw32, JT4, FR(M));
        else
          J.Move(jw32, JT4, R(M));
        end;
        if TOp(I.Kind) in [oMOVBS, oMOVBS4, oMOVBS0, oMOVBSG, oMOVBM] then
          Store(1)
        else if TOp(I.Kind) in [oMOVWS, oMOVWS4, oMOVWS0, oMOVWSG, oMOVWM] then
          Store(2)
        else
          Store(4);
        if TOp(I.Kind) in [oMOVLM, oFMOVSTM, oMOVBM, oMOVWM] then
          J.Move(jw32, R(N), JT0);
      end;
    oPREF:
      begin
        // (A store queue's address: its write, by the handler.)
        UseSlow;
        J.Move(jw32, JT0, R(N));
        J.Alu(jaAnd, jw32, JT0, Imm($FC000000));
        J.Branch(jcEq, jw32, JT0, Imm($E0000000), SlowL);
      end;
    oFNEG:
      J.Alu(jaXor, jw32, FR(N), Imm($80000000));
    oFABS:
      J.Alu(jaAnd, jw32, FR(N), Imm($7FFFFFFF));
    oFSCHG:
      J.Alu(jaXor, jw32, Field(O.FPSCR), JImm(FPSCRSZ));
    oFMOVD:
      begin
        J.Move(jw64, JT0, Pair(M));
        J.Move(jw64, Pair(N), JT0);
      end;
    oFMOVDLD, oFMOVDLD0, oFMOVDLDP:
      begin
        if TOp(I.Kind) = oFMOVDLD0 then
          Address(R(M), R(0))
        else
          J.Move(jw32, JT0, R(M));
        Load(8);
        if TOp(I.Kind) = oFMOVDLDP then
          J.Alu(jaAdd, jw32, R(M), JImm(8));
        SwapHalves(jrT2);
        J.Move(jw64, Pair(N), JT2);
      end;
    oFMOVDST, oFMOVDST0, oFMOVDSTM:
      begin
        J.Move(jw64, JT4, Pair(M));
        SwapHalves(jrT4);
        case TOp(I.Kind) of
          oFMOVDST0:
            Address(R(N), R(0));
          oFMOVDSTM:
            Address(R(N), JImm(-8));
        else
          J.Move(jw32, JT0, R(N));
        end;
        Store(8);
        if TOp(I.Kind) = oFMOVDSTM then
          J.Move(jw32, R(N), JT0);
      end;
    oSTSMPR, oSTSMMACL, oSTSMMACH, oSTCMGBR, oSTSMFPUL, oSTCMBANK, oSTCMSSR, oSTCMSPC:
      begin
        case TOp(I.Kind) of
          oSTSMPR:
            J.Move(jw32, JT4, Field(O.PR));
          oSTSMMACL:
            J.Move(jw32, JT4, Field(O.MACL));
          oSTSMMACH:
            J.Move(jw32, JT4, Field(O.MACH));
          oSTCMBANK:
            J.Move(jw32, JT4, Field(NativeInt(@TSH4(nil).S.RBank[M])));
          oSTCMSSR:
            J.Move(jw32, JT4, Field(NativeInt(@TSH4(nil).S.SSR)));
          oSTCMSPC:
            J.Move(jw32, JT4, Field(NativeInt(@TSH4(nil).S.SPC)));
          oSTCMGBR:
            J.Move(jw32, JT4, Field(O.GBR));
        else
          J.Move(jw32, JT4, Field(O.FPUL));
        end;
        Address(R(N), JImm(-4));
        Store(4);
        J.Move(jw32, R(N), JT0);
      end;
    oLDSMPR, oLDSMMACL, oLDSMMACH, oLDCMGBR, oLDSMFPUL, oLDCMBANK, oLDCMSSR, oLDCMSPC:
      begin
        J.Move(jw32, JT0, R(N));
        Load(4);
        J.Alu(jaAdd, jw32, R(N), JImm(4));
        case TOp(I.Kind) of
          oLDSMPR:
            J.Move(jw32, Field(O.PR), JT2);
          oLDSMMACL:
            J.Move(jw32, Field(O.MACL), JT2);
          oLDSMMACH:
            J.Move(jw32, Field(O.MACH), JT2);
          oLDCMBANK:
            J.Move(jw32, Field(NativeInt(@TSH4(nil).S.RBank[M])), JT2);
          oLDCMSSR:
            J.Move(jw32, Field(NativeInt(@TSH4(nil).S.SSR)), JT2);
          oLDCMSPC:
            J.Move(jw32, Field(NativeInt(@TSH4(nil).S.SPC)), JT2);
          oLDCMGBR:
            J.Move(jw32, Field(O.GBR), JT2);
        else
          J.Move(jw32, Field(O.FPUL), JT2);
        end;
      end;
  end;
  J.Bind(Back);
end;

function TSH4.JitRun(var B: PSH4Block; out Next: Cardinal): Integer;
begin
  // B's code and the blocks it went on into (RunBlocks found B and did its
  // checks before it). -1: RunBlocks's work after the last block done (B that
  // block); else the last block ran (B) as Execute returns for it, with
  // FFusedExtra, and nothing after it was done.
  Next := 0;
  Inc(FJitRuns);
  var Status := FJit.Invoke(FJit.Base + FJitEnter, NativeUInt(Self), NativeUInt(@FJitCtx), NativeUInt(B.Native),
    NativeUInt(B));
  B := FJitCtx.Block;
  case Status of
    JitStatusDone:
      Result := -1;
    JitStatusEnded:
      begin
        Next := FJitCtx.Next;
        Result := B.Count + FFusedExtra;
      end;
  else
    Result := JitStopped(B, FJitCtx.Done, Next) + FFusedExtra;
  end;
end;

function TSH4.JitStopped(B: PSH4Block; Done: Integer; out Next: Cardinal): Integer;
var
  I: PSH4Inst;
begin
  // Execute's end where B's code left: a handler stopped it before
  // instruction Done, or all ran (Done = B.Count) with a fault or exception
  // noted.
  Result := Done;
  I := B.Insts + Done;
  if Done < B.Count then
  begin
    if FStop = StopTrap then
    begin
      FStop := StopNone;
      Inc(Result);
      Next := S.PC;
      Exit;
    end;
    if FStop = StopLeave then
    begin
      FStop := StopNone;
      Inc(Result);
      Inc(I);
    end;
  end;

  if FFault or FExcepted then
  begin
    FFault := False;
    Fault(S.EXPEVT, I^, (I.Flags and IFSlot) <> 0);
    Next := S.PC;
    Exit;
  end;

  Dec(I);
  if FJumped then
    Next := FJumpTarget
  else if (I.Flags and IFDelayed) <> 0 then
    Next := I.Addr + 2
  else if S.DelaySlot then
  begin
    Next := S.DelayTarget;
    S.DelaySlot := False;
    if S.RTEPending then
    begin
      S.RTEPending := False;
      SetSRValue(S.RTESR);
    end;
  end
  else if TOp(I.Kind) in [oROTDIV, oDIVROT] then
    Next := I.Addr + (I.Imm and $FFFF) * 4
  else
    Next := I.Addr + 2;
end;

function TSH4.JitExits(Reason: Integer): Int64;
begin
  Result := FJitExits[Reason and High(FJitExits)];
end;

procedure TSH4.JitRTE;
begin
  // (Execute's end after RTE's delay slot.)
  S.RTEPending := False;
  SetSRValue(S.RTESR);
end;

procedure TSH4.SerializeState(Archive: TStateArchive);
begin
  Archive.Field(S, SizeOf(S));
  if Archive.Loading then
  begin
    S.T := S.T and 1;
    S.SR := S.SR and SH4SRWriteMask and not Cardinal(SRT);
    S.FPSCR := S.FPSCR and SH4FPSCRMask;
    FFault := False;
    BuildMaps;
    ClearBlocks;
    UpdateUTLBKeys;
    TLBFlush;
  end;
end;

procedure InitOps;
begin
  for var K := Low(TOp) to High(TOp) do
    @SH4Ops[K] := @TSH4.OpNOP;
  @SH4Ops[oADD] := @TSH4.OpADD;
  @SH4Ops[oADDC] := @TSH4.OpADDC;
  @SH4Ops[oADDI] := @TSH4.OpADDI;
  @SH4Ops[oADDV] := @TSH4.OpADDV;
  @SH4Ops[oAND] := @TSH4.OpAND;
  @SH4Ops[oANDB] := @TSH4.OpANDB;
  @SH4Ops[oANDI] := @TSH4.OpANDI;
  @SH4Ops[oBF] := @TSH4.OpBF;
  @SH4Ops[oBFS] := @TSH4.OpBFS;
  @SH4Ops[oBRA] := @TSH4.OpBRA;
  @SH4Ops[oBRAF] := @TSH4.OpBRAF;
  @SH4Ops[oBSR] := @TSH4.OpBSR;
  @SH4Ops[oBSRF] := @TSH4.OpBSRF;
  @SH4Ops[oBT] := @TSH4.OpBT;
  @SH4Ops[oBTS] := @TSH4.OpBTS;
  @SH4Ops[oCLRMAC] := @TSH4.OpCLRMAC;
  @SH4Ops[oCLRS] := @TSH4.OpCLRS;
  @SH4Ops[oCLRT] := @TSH4.OpCLRT;
  @SH4Ops[oCMPEQ] := @TSH4.OpCMPEQ;
  @SH4Ops[oCMPEQI] := @TSH4.OpCMPEQI;
  @SH4Ops[oCMPGE] := @TSH4.OpCMPGE;
  @SH4Ops[oCMPGT] := @TSH4.OpCMPGT;
  @SH4Ops[oCMPHI] := @TSH4.OpCMPHI;
  @SH4Ops[oCMPHS] := @TSH4.OpCMPHS;
  @SH4Ops[oCMPPL] := @TSH4.OpCMPPL;
  @SH4Ops[oCMPPZ] := @TSH4.OpCMPPZ;
  @SH4Ops[oCMPSTR] := @TSH4.OpCMPSTR;
  @SH4Ops[oDABS] := @TSH4.OpDABS;
  @SH4Ops[oDADD] := @TSH4.OpDADD;
  @SH4Ops[oDCMPEQ] := @TSH4.OpDCMPEQ;
  @SH4Ops[oDCMPGT] := @TSH4.OpDCMPGT;
  @SH4Ops[oDDIV] := @TSH4.OpDADD;
  @SH4Ops[oDFLOAT] := @TSH4.OpDFLOAT;
  @SH4Ops[oDFTRC] := @TSH4.OpDFTRC;
  @SH4Ops[oDIV0S] := @TSH4.OpDIV0S;
  @SH4Ops[oDIV0U] := @TSH4.OpDIV0U;
  @SH4Ops[oDIV1] := @TSH4.OpDIV1;
  @SH4Ops[oDIVROT] := @TSH4.OpROTDIV;
  @SH4Ops[oDMUL] := @TSH4.OpDADD;
  @SH4Ops[oDMULS] := @TSH4.OpDMULS;
  @SH4Ops[oDMULU] := @TSH4.OpDMULU;
  @SH4Ops[oDNEG] := @TSH4.OpDNEG;
  @SH4Ops[oDSQRT] := @TSH4.OpDSQRT;
  @SH4Ops[oDSUB] := @TSH4.OpDADD;
  @SH4Ops[oDT] := @TSH4.OpDT;
  @SH4Ops[oEXTSB] := @TSH4.OpEXTSB;
  @SH4Ops[oEXTSW] := @TSH4.OpEXTSW;
  @SH4Ops[oEXTUB] := @TSH4.OpEXTUB;
  @SH4Ops[oEXTUW] := @TSH4.OpEXTUW;
  @SH4Ops[oFABS] := @TSH4.OpFABS;
  @SH4Ops[oFADD] := @TSH4.OpFADD;
  @SH4Ops[oFCMPEQ] := @TSH4.OpFCMPEQ;
  @SH4Ops[oFCMPGT] := @TSH4.OpFCMPGT;
  @SH4Ops[oFCNVDS] := @TSH4.OpFCNVDS;
  @SH4Ops[oFCNVSD] := @TSH4.OpFCNVSD;
  @SH4Ops[oFDIV] := @TSH4.OpFDIV;
  @SH4Ops[oFIPR] := @TSH4.OpFIPR;
  @SH4Ops[oFLDI0] := @TSH4.OpFLDI0;
  @SH4Ops[oFLDI1] := @TSH4.OpFLDI1;
  @SH4Ops[oFLDS] := @TSH4.OpFLDS;
  @SH4Ops[oFLOAT] := @TSH4.OpFLOAT;
  @SH4Ops[oFMAC] := @TSH4.OpFMAC;
  @SH4Ops[oFMOV] := @TSH4.OpFMOV;
  @SH4Ops[oFMOVD] := @TSH4.OpFMOVD;
  @SH4Ops[oFMOVDLD] := @TSH4.OpFMOVDLD;
  @SH4Ops[oFMOVDLD0] := @TSH4.OpFMOVDLD;
  @SH4Ops[oFMOVDLDP] := @TSH4.OpFMOVDLD;
  @SH4Ops[oFMOVDST] := @TSH4.OpFMOVDST;
  @SH4Ops[oFMOVDST0] := @TSH4.OpFMOVDST;
  @SH4Ops[oFMOVDSTM] := @TSH4.OpFMOVDST;
  @SH4Ops[oFMOVLD] := @TSH4.OpFMOVLD;
  @SH4Ops[oFMOVLD0] := @TSH4.OpFMOVLD0;
  @SH4Ops[oFMOVLDP] := @TSH4.OpFMOVLDP;
  @SH4Ops[oFMOVST] := @TSH4.OpFMOVST;
  @SH4Ops[oFMOVST0] := @TSH4.OpFMOVST0;
  @SH4Ops[oFMOVSTM] := @TSH4.OpFMOVSTM;
  @SH4Ops[oFMUL] := @TSH4.OpFMUL;
  @SH4Ops[oFNEG] := @TSH4.OpFNEG;
  @SH4Ops[oFPUDisabled] := @TSH4.OpIllegal;
  @SH4Ops[oFRCHG] := @TSH4.OpFRCHG;
  @SH4Ops[oFSCA] := @TSH4.OpFSCA;
  @SH4Ops[oFSCHG] := @TSH4.OpFSCHG;
  @SH4Ops[oFSQRT] := @TSH4.OpFSQRT;
  @SH4Ops[oFSRRA] := @TSH4.OpFSRRA;
  @SH4Ops[oFSTS] := @TSH4.OpFSTS;
  @SH4Ops[oFSUB] := @TSH4.OpFSUB;
  @SH4Ops[oFTRC] := @TSH4.OpFTRC;
  @SH4Ops[oFTRV] := @TSH4.OpFTRV;
  @SH4Ops[oIllegal] := @TSH4.OpIllegal;
  @SH4Ops[oJMP] := @TSH4.OpJMP;
  @SH4Ops[oJSR] := @TSH4.OpJSR;
  @SH4Ops[oLDCBANK] := @TSH4.OpLDCBANK;
  @SH4Ops[oLDCDBR] := @TSH4.OpLDCDBR;
  @SH4Ops[oLDCGBR] := @TSH4.OpLDCGBR;
  @SH4Ops[oLDCMBANK] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDCMDBR] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDCMGBR] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDCMSPC] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDCMSR] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDCMSSR] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDCMVBR] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDCSPC] := @TSH4.OpLDCSPC;
  @SH4Ops[oLDCSR] := @TSH4.OpLDCSR;
  @SH4Ops[oLDCSSR] := @TSH4.OpLDCSSR;
  @SH4Ops[oLDCVBR] := @TSH4.OpLDCVBR;
  @SH4Ops[oLDSFPSCR] := @TSH4.OpLDSFPSCR;
  @SH4Ops[oLDSFPUL] := @TSH4.OpLDSFPUL;
  @SH4Ops[oLDSMACH] := @TSH4.OpLDSMACH;
  @SH4Ops[oLDSMACL] := @TSH4.OpLDSMACL;
  @SH4Ops[oLDSMFPSCR] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDSMFPUL] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDSMMACH] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDSMMACL] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDSMPR] := @TSH4.OpLDCMSR;
  @SH4Ops[oLDSPR] := @TSH4.OpLDSPR;
  @SH4Ops[oLDTLB] := @TSH4.OpLDTLB;
  @SH4Ops[oMACL] := @TSH4.OpMACL;
  @SH4Ops[oMACW] := @TSH4.OpMACW;
  @SH4Ops[oMOV] := @TSH4.OpMOV;
  @SH4Ops[oMOVA] := @TSH4.OpMOVA;
  @SH4Ops[oMOVBL] := @TSH4.OpMOVBL;
  @SH4Ops[oMOVBL0] := @TSH4.OpMOVBL0;
  @SH4Ops[oMOVBL4] := @TSH4.OpMOVBL4;
  @SH4Ops[oMOVBLG] := @TSH4.OpMOVBLG;
  @SH4Ops[oMOVBM] := @TSH4.OpMOVBM;
  @SH4Ops[oMOVBP] := @TSH4.OpMOVBP;
  @SH4Ops[oMOVBS] := @TSH4.OpMOVBS;
  @SH4Ops[oMOVBS0] := @TSH4.OpMOVBS0;
  @SH4Ops[oMOVBS4] := @TSH4.OpMOVBS4;
  @SH4Ops[oMOVBSG] := @TSH4.OpMOVBSG;
  @SH4Ops[oMOVCAL] := @TSH4.OpMOVCAL;
  @SH4Ops[oMOVI] := @TSH4.OpMOVI;
  @SH4Ops[oMOVLL] := @TSH4.OpMOVLL;
  @SH4Ops[oMOVLL0] := @TSH4.OpMOVLL0;
  @SH4Ops[oMOVLL4] := @TSH4.OpMOVLL4;
  @SH4Ops[oMOVLLG] := @TSH4.OpMOVLLG;
  @SH4Ops[oMOVLM] := @TSH4.OpMOVLM;
  @SH4Ops[oMOVLP] := @TSH4.OpMOVLP;
  @SH4Ops[oMOVLPC] := @TSH4.OpMOVLPC;
  @SH4Ops[oMOVLS] := @TSH4.OpMOVLS;
  @SH4Ops[oMOVLS0] := @TSH4.OpMOVLS0;
  @SH4Ops[oMOVLS4] := @TSH4.OpMOVLS4;
  @SH4Ops[oMOVLSG] := @TSH4.OpMOVLSG;
  @SH4Ops[oMOVT] := @TSH4.OpMOVT;
  @SH4Ops[oMOVWL] := @TSH4.OpMOVWL;
  @SH4Ops[oMOVWL0] := @TSH4.OpMOVWL0;
  @SH4Ops[oMOVWL4] := @TSH4.OpMOVWL4;
  @SH4Ops[oMOVWLG] := @TSH4.OpMOVWLG;
  @SH4Ops[oMOVWM] := @TSH4.OpMOVWM;
  @SH4Ops[oMOVWP] := @TSH4.OpMOVWP;
  @SH4Ops[oMOVWPC] := @TSH4.OpMOVWPC;
  @SH4Ops[oMOVWS] := @TSH4.OpMOVWS;
  @SH4Ops[oMOVWS0] := @TSH4.OpMOVWS0;
  @SH4Ops[oMOVWS4] := @TSH4.OpMOVWS4;
  @SH4Ops[oMOVWSG] := @TSH4.OpMOVWSG;
  @SH4Ops[oMULL] := @TSH4.OpMULL;
  @SH4Ops[oMULSW] := @TSH4.OpMULSW;
  @SH4Ops[oMULUW] := @TSH4.OpMULUW;
  @SH4Ops[oNEG] := @TSH4.OpNEG;
  @SH4Ops[oNEGC] := @TSH4.OpNEGC;
  @SH4Ops[oNOT] := @TSH4.OpNOT;
  @SH4Ops[oOR] := @TSH4.OpOR;
  @SH4Ops[oORB] := @TSH4.OpANDB;
  @SH4Ops[oORI] := @TSH4.OpORI;
  @SH4Ops[oPREF] := @TSH4.OpPREF;
  @SH4Ops[oROTCL] := @TSH4.OpROTCL;
  @SH4Ops[oROTCR] := @TSH4.OpROTCR;
  @SH4Ops[oROTDIV] := @TSH4.OpROTDIV;
  @SH4Ops[oROTL] := @TSH4.OpROTL;
  @SH4Ops[oROTR] := @TSH4.OpROTR;
  @SH4Ops[oRTE] := @TSH4.OpRTE;
  @SH4Ops[oRTS] := @TSH4.OpRTS;
  @SH4Ops[oSETS] := @TSH4.OpSETS;
  @SH4Ops[oSETT] := @TSH4.OpSETT;
  @SH4Ops[oSHAD] := @TSH4.OpSHAD;
  @SH4Ops[oSHAL] := @TSH4.OpSHAL;
  @SH4Ops[oSHAR] := @TSH4.OpSHAR;
  @SH4Ops[oSHLD] := @TSH4.OpSHLD;
  @SH4Ops[oSHLL] := @TSH4.OpSHAL;
  @SH4Ops[oSHLL16] := @TSH4.OpSHLL16;
  @SH4Ops[oSHLL2] := @TSH4.OpSHLL2;
  @SH4Ops[oSHLL8] := @TSH4.OpSHLL8;
  @SH4Ops[oSHLR] := @TSH4.OpSHLR;
  @SH4Ops[oSHLR16] := @TSH4.OpSHLR16;
  @SH4Ops[oSHLR2] := @TSH4.OpSHLR2;
  @SH4Ops[oSHLR8] := @TSH4.OpSHLR8;
  @SH4Ops[oSLEEP] := @TSH4.OpSLEEP;
  @SH4Ops[oSTCBANK] := @TSH4.OpSTCBANK;
  @SH4Ops[oSTCDBR] := @TSH4.OpSTCDBR;
  @SH4Ops[oSTCGBR] := @TSH4.OpSTCGBR;
  @SH4Ops[oSTCMBANK] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTCMDBR] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTCMGBR] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTCMSGR] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTCMSPC] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTCMSR] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTCMSSR] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTCMVBR] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTCSGR] := @TSH4.OpSTCSGR;
  @SH4Ops[oSTCSPC] := @TSH4.OpSTCSPC;
  @SH4Ops[oSTCSR] := @TSH4.OpSTCSR;
  @SH4Ops[oSTCSSR] := @TSH4.OpSTCSSR;
  @SH4Ops[oSTCVBR] := @TSH4.OpSTCVBR;
  @SH4Ops[oSTSFPSCR] := @TSH4.OpSTSFPSCR;
  @SH4Ops[oSTSFPUL] := @TSH4.OpSTSFPUL;
  @SH4Ops[oSTSMACH] := @TSH4.OpSTSMACH;
  @SH4Ops[oSTSMACL] := @TSH4.OpSTSMACL;
  @SH4Ops[oSTSMFPSCR] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTSMFPUL] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTSMMACH] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTSMMACL] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTSMPR] := @TSH4.OpSTCMSR;
  @SH4Ops[oSTSPR] := @TSH4.OpSTSPR;
  @SH4Ops[oSUB] := @TSH4.OpSUB;
  @SH4Ops[oSUBC] := @TSH4.OpSUBC;
  @SH4Ops[oSUBV] := @TSH4.OpSUBV;
  @SH4Ops[oSWAPB] := @TSH4.OpSWAPB;
  @SH4Ops[oSWAPW] := @TSH4.OpSWAPW;
  @SH4Ops[oSlotFPUDisabled] := @TSH4.OpIllegal;
  @SH4Ops[oSlotIllegal] := @TSH4.OpIllegal;
  @SH4Ops[oTASB] := @TSH4.OpTASB;
  @SH4Ops[oTRAPA] := @TSH4.OpTRAPA;
  @SH4Ops[oTST] := @TSH4.OpTST;
  @SH4Ops[oTSTB] := @TSH4.OpANDB;
  @SH4Ops[oTSTI] := @TSH4.OpTSTI;
  @SH4Ops[oXOR] := @TSH4.OpXOR;
  @SH4Ops[oXORB] := @TSH4.OpANDB;
  @SH4Ops[oXORI] := @TSH4.OpXORI;
  @SH4Ops[oXTRCT] := @TSH4.OpXTRCT;
  // Share guest FPU exception handling with the generated-code call path.
  // Register and memory moves leave the arithmetic status unchanged.
  // The special vector/approximation handlers implement their own measured
  // status and trap rules, shared unchanged with JIT through SH4Ops.
  for var K in [oFADD, oFSUB, oFMUL, oFDIV, oFMAC, oFSQRT, oFCMPEQ, oFCMPGT, oFLOAT, oFTRC, oDADD, oDSUB, oDMUL, oDDIV, oDSQRT, oDCMPEQ, oDCMPGT, oDFLOAT, oDFTRC, oFCNVSD, oFCNVDS] do
  begin
    SH4FPOps[K] := SH4Ops[K];
    @SH4Ops[K] := @TSH4.OpFPUChecked;
  end;
  {$IF Defined(CPUX64) or Defined(CPUARM64)}
  @SH4Ops[oFADD] := @TSH4.OpFADDChecked;
  @SH4Ops[oFSUB] := @TSH4.OpFSUBChecked;
  @SH4Ops[oFMUL] := @TSH4.OpFMULChecked;
  @SH4Ops[oFDIV] := @TSH4.OpFDIVChecked;
  @SH4Ops[oFMAC] := @TSH4.OpFMACChecked;
  @SH4Ops[oFCMPEQ] := @TSH4.OpFCMPEQChecked;
  @SH4Ops[oFCMPGT] := @TSH4.OpFCMPGTChecked;
  @SH4Ops[oFSQRT] := @TSH4.OpFSQRTChecked;
  @SH4Ops[oFLOAT] := @TSH4.OpFLOATChecked;
  @SH4Ops[oFTRC] := @TSH4.OpFTRCChecked;
  {$ENDIF}
end;

initialization
  InitOps;

end.

