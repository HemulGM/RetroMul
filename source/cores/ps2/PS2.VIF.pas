unit PS2.VIF;

// VIF0/VIF1: the VIFcode stream from DMA channels 0/1 or the FIFOs. All
// commands (NOP, STCYCL, OFFSET, BASE, ITOP, STMOD, MSKPATH3, MARK, FLUSH*,
// MSCAL/MSCALF/MSCNT, STMASK, STROW, STCOL, MPG, DIRECT/DIRECTHL, UNPACK in
// every format with write cycles, masks and modes), double buffering of
// VU1 data (BASE/OFST/TOPS/TOP), the IRQ bit and the registers. VU micro
// programs run to their end when started; the VU then stays busy for the
// cycles they took, and FLUSHE/FLUSH/FLUSHA/MSCAL/MSCALF/MSCNT/MPG wait for
// that window to pass (the DMA channel waits with them).
// References: EE User's Manual (VIF chapter), ps2tek.
{$IFDEF PS2_CHECKED}
  {$Q+}
  {$R+}
{$ELSE}
  {$O+}
  {$Q-}
  {$R-}
{$ENDIF}
{$POINTERMATH ON}

interface

uses
  System.SysUtils, System.Math, System.Classes, System.SyncObjs, Core.Snapshots, PS2.Types, PS2.Scheduler,
  PS2.EE.Bus, PS2.DMAC, PS2.VU, PS2.GIF, PS2.VU1Domain;

type
  TPS2VIFHeldWords = array[0..79] of Cardinal;

  TPS2VIFState = record
    STAT, ERR, MARK, CYCLE, MODE, NUM, MASK, CODE, ITOPS, BASE, OFST, TOPS, ITOP, TOP: Cardinal;
    Row, Col: array[0..3] of Cardinal;
    // Current command and the words it still expects.
    Command: Cardinal;
    Remaining: Integer;
    // UNPACK progress: vectors written, write-cycle counters, address.
    UnpackAddr, UnpackCount, CycleIndex, CycleWritten: Integer;
    UnpackBits: UInt64;
    UnpackBitCount: Integer;
    // 32-bit elements (up to 128 bits a vector) collect as words.
    UnpackWords: array[0..3] of Cardinal;
    // MPG progress (in 32-bit words).
    MPGAddr: Cardinal;
    DBF: Boolean;
    // Stall on the next command: after an interrupt bit (VIS) or STOP (VSS).
    StallNext, StopNext: Boolean;
    // A command that needs the VU idle waits for its busy window to pass.
    WaitVU: Boolean;
    Path3Masked: Boolean;
    // Words the stalled VIF holds (its FIFO and the rest of the current
    // quadword), oldest first.
    Held: TPS2VIFHeldWords;
    HeldCount: Integer;
  end;

  PPS2VIFState = ^TPS2VIFState;

  // What the VIF registers read from (a copy answers reads later).
  TPS2VIFRegisters = record
    STAT, ERR, MARK, CYCLE, MODE, NUM, MASK, CODE, ITOPS, BASE, OFST, TOPS, ITOP, TOP: Cardinal;
    Row, Col: array[0..3] of Cardinal;
    Remaining, HeldCount: Integer;
    DBF, Path3Masked: Boolean;
  end;

  // VIF1's part of the VU1 domain, kept to go back to (with the counts
  // measurements read).
  TPS2VIFSaved = record
    S: TPS2VIFState;
    DirectBuf: TPS2Reg128;
    DirectWords: Integer;
    DirectSent: Boolean;
    Words, Starts, Unfinished: Int64;
  end;

  // Host-only handoff between the VU1 domain and the EE while it waits.
  TPS2VIFPreparedSpan = record
    Offset: Cardinal;
    First, Count: Integer;
  end;

  TPS2VIFPreparedCheckpoint = record
    Count, SpanCount: Integer;
    // The unchanged FIFO and its count need no per-command copy.
    After: array[0..SizeOf(TPS2VIFState) - SizeOf(TPS2VIFHeldWords) - SizeOf(Integer) - 1] of Byte;
  end;
  PPS2VIFPreparedCheckpoint = ^TPS2VIFPreparedCheckpoint;

  TPS2VIFPreparedPrefix = record
    Status, Published: Integer;
    StartWord, Count, VectorCount, SpanCount: Integer;
    ResumeCount: Integer;
    Before: TPS2VIFState;
    Checkpoints: array[0..79] of TPS2VIFPreparedCheckpoint;
    Spans: array[0..159] of TPS2VIFPreparedSpan;
    Values: array[0..319] of TPS2Reg128;
    // One immutable owner checkpoint, claimed independently by the worker.
    OwnerStatus, OwnerCount: Integer;
    OwnerAfter: array[0..SizeOf(TPS2VIFState) - SizeOf(TPS2VIFHeldWords) - SizeOf(Integer) - 1] of Byte;
  end;

  TPS2VIF = class(TPS2Device)
  private
    FIndex: Integer;
    FVU: TPS2VUCore;
    FGIF: TPS2GIF;
    FCode, FData: PByte;
    FCodeMask, FDataMask: Cardinal;
    FOnInterrupt: TProc;
    FOnResume: TProc;
    FScheduler: TPS2Scheduler;
    FDirectBuf: TPS2Reg128;
    FDirectWords: Integer;
    // DIRECT data went to the GIF (not yet taken).
    FDirectSent: Boolean;
    FDomain: TPS2VU1Domain;
  const
    PrepIdle = 0;
    PrepReady = 1;
    PrepWorking = 2;
    PrepDone = 3;
    PrepCancelled = 4;
  private type
    TPS2VIFInput = (viDirect, viHeld, viHeldRun);
  private
    FPrepared: TPS2VIFPreparedPrefix;
    FPreparedHeldAt: Integer;
    FPreparedParser: TPS2VIF;
    FPreparedWorker: TThread;
    FPreparedWake: TEvent;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    FPreparedSleeping: Integer;
    FPreparedWorkerFailed: Boolean;
    function EnsurePreparedWorker: Boolean;
    function PreparedPrefixLength(StartWord: Integer): Integer;
    function PreparedMatches(StartWord: Integer; const Before: TPS2VIFState): Boolean;
    procedure PublishPreparedPrefix;
    procedure ExtendPreparedPrefix(StartWord: Integer; const Before: TPS2VIFState);
    procedure OfferPreparedPrefix(StartWord: Integer; Waiting: Boolean = False);
{$ENDIF}
    procedure CancelPreparedPrefix;
    function PreparedFIFOContains(const Current: TPS2VIFState): Boolean;
    procedure OfferWaitingPrefix;
    function ApplyPreparedPrefix(var Taken: Integer): Boolean;
    procedure OfferOwnerCheckpoint(Taken: Integer);
    procedure StartCommand(W: Cardinal);
    // Diagnostics lines, apart: no string temporaries in the hot routines.
    procedure LogStartVU(Address: Cardinal);
    procedure RunCapturing(Address: Cardinal);
    procedure NoteUnfinished(Address: Cardinal);
    procedure LogPath3Mask;
    procedure LogUnpack(Cmd: Cardinal; Num, Addr: Integer; Imm: Cardinal);
    function UploadMicroQuads(Data: PCardinal; Available: Integer): Integer;
    procedure UnpackWord(W: Cardinal);
    function UnpackRawWords(Data: PCardinal; Count: Integer): Integer;
    function UnpackRun(Data: PCardinal; Count: Integer): Integer;
    procedure WriteContiguous(Data: PCardinal; Target: PPS2Reg128; Kind, Mask: Cardinal; N, WordsPerVector: Integer);
    function UnpackContiguous(Data: PCardinal; Count, WordsPerVector: Integer): Integer;
    function CompleteUnpackCommand(Data: PCardinal; Count: Integer; Source: TPS2VIFInput = viDirect): Integer;
    function UnpackGroups(Data: PCardinal; Count: Integer): Integer;
    function UnpackPlain(Data: PCardinal; Count, VN, VL, PerVector: Integer; Unsigned: Boolean; CL, WL: Integer): Integer;
    procedure WriteVector(const V: TPS2Reg128);
    procedure WriteMasked(const V: TPS2Reg128; P: PPS2Reg128);
    procedure FinishCommand;
    procedure StartVU(Address: Cardinal);
    procedure ProcessWord(W: Cardinal);
    function ConsumePadding(Data: PCardinal; At, Limit: Integer; W: Cardinal): Integer; inline;
    function Stalled: Boolean; inline;
    function Blocked: Boolean;
    function Waits(W: Cardinal): Boolean;
    function Now: Int64; inline;
    function Hold(W: Cardinal): Boolean;
    function FeedWords(Data: PCardinal; Count, Available: Integer): Integer;
    procedure Release;
  public
    S: TPS2VIFState;
    // Words processed (diagnostics).
    Words: Int64;
    // Micro programs started, and those still running after the step limit.
    Starts, Unfinished: Int64;
    // Diagnostics: where the last program that did not end started and was.
    LastUnfinishedStart, LastUnfinishedPC: Cardinal;
    LastUnfinishedVI: array[0..15] of Cardinal;
    // Diagnostics: with CaptureUnfinished, the code, data and VI registers
    // the first program that did not end started with.
    CaptureUnfinished: Boolean;
    UnfinishedCapture: TBytes;
    // Diagnostics (with CaptureUnfinished): the last command words with
    // TOPS and the UNPACK address they started at; UnfinishedCommands is
    // the ring at the first program that did not end (oldest first).
    // Data words are in the ring too (second entry EEEEEEEEh).
    CommandRing: array[0..2047] of array[0..2] of Cardinal;
    CommandRingPos: Integer;
    UnfinishedCommands: TArray<Cardinal>;
    constructor Create(Index: Integer; VU: TPS2VUCore; GIF: TPS2GIF; Code, Data: PByte; CodeSize, DataSize: Cardinal);
    destructor Destroy; override;
    function PreparedPrefixPending: Boolean; inline;
    procedure PrepareHeldPrefix;
    procedure Reset;
    // Feeds 32-bit words; a stalled VIF holds them while it has room.
    // Returns how many were taken.
    function Feed(Data: PCardinal; Count: Integer): Integer;
    // Feeds DMA quadwords; returns how many were taken (fewer: the stalled
    // VIF's FIFO is full and the channel waits for OnResume).
    function FeedQuads(Data: PCardinal; Count: Integer): Integer;
    // Whether DIRECT data went to the GIF since the last call.
    function TakeDirectSent: Boolean;
    function Read(Address: Cardinal; Size: Integer): UInt64; override;
    procedure GetRegisters(out R: TPS2VIFRegisters);
    procedure SaveDomain(out C: TPS2VIFSaved);
    procedure RestoreDomain(const C: TPS2VIFSaved);
    // The register at Offset of VIF Index (VUBusy: its VU's busy window has
    // not passed).
    class function RegisterValue(const R: TPS2VIFRegisters; Index: Integer; Offset: Cardinal; VUBusy: Boolean): Cardinal; static;
    procedure Write(Address: Cardinal; Value: UInt64; Size: Integer); override;
    procedure WriteFIFO(Address: Cardinal; const Value: TPS2Reg128); override;
    procedure SerializeState(State: TStateArchive);
    property OnInterrupt: TProc read FOnInterrupt write FOnInterrupt;
    // The stall ended and the FIFO has room: a waiting DMA channel goes on.
    property OnResume: TProc read FOnResume write FOnResume;
    // EE time for the VU busy window; the VIF0/VIF1 event wakes a command
    // that waits for it.
    property Scheduler: TPS2Scheduler read FScheduler write FScheduler;
    // VIF1: the VU1 domain it belongs to (its time; nil: the scheduler's).
    property Domain: TPS2VU1Domain read FDomain write FDomain;
    // Scheduler event: the VU program a command waited for has ended.
    procedure Wake;
  end;

var
  // UNPACK and DIRECT data taken many words at once where it can (tests
  // compare it with one word at a time).
  PS2VIFRuns: Boolean = True;

type
  TPS2VIFPort = class(TPS2DMAPort)
  private
    FVIF: TPS2VIF;
  public
    constructor Create(VIF: TPS2VIF);
    function Push(Channel: Integer; Data: PByte; Count: Integer): Integer; override;
    function Pull(Channel: Integer; Data: PByte; Count: Integer): Integer; override;
    procedure Tag(Channel: Integer; const Tag: TPS2Reg128); override;
    function TagRoom(Channel: Integer): Boolean; override;
    function BusyFromGS: Boolean; override;
    function TakeBusyCycles: Int64; override;
  end;

implementation

{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
uses
  PS2.VU.Float;

// V4-8 unsigned plus ROW. No padding is read past the last source word.
// One source word expands to one 16-byte destination vector.
procedure ExpandBytesRow(Source: PCardinal; Target: PByte; Row: PCardinal; Count: Integer);
asm
        .       NOFRAME
        vbroadcasti128 ymm4, [r8]
        cmp     r9d, 8
        jb      @@Pairs

@@Eight:
        vpmovzxbd ymm0, qword ptr[rcx]
        vpmovzxbd ymm1, qword ptr[rcx + 8]
        vpmovzxbd ymm2, qword ptr[rcx + 16]
        vpmovzxbd ymm3, qword ptr[rcx + 24]
        vpaddd  ymm0, ymm0, ymm4
        vpaddd  ymm1, ymm1, ymm4
        vpaddd  ymm2, ymm2, ymm4
        vpaddd  ymm3, ymm3, ymm4
        vmovdqu [rdx], ymm0
        vmovdqu [rdx + 32], ymm1
        vmovdqu [rdx + 64], ymm2
        vmovdqu [rdx + 96], ymm3
        add     rcx, 32
        add     rdx, 128
        sub     r9d, 8
        cmp     r9d, 8
        jae     @@Eight

@@Pairs:
        cmp     r9d, 2
        jb      @@Tail
        vpmovzxbd ymm0, qword ptr[rcx]
        vpaddd  ymm0, ymm0, ymm4
        vmovdqu [rdx], ymm0
        add     rcx, 8
        add     rdx, 32
        sub     r9d, 2
        jmp     @@Pairs

@@Tail:
        test    r9d, r9d
        jz      @@Done
        vpmovzxbd xmm0, dword ptr[rcx]
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [rdx], xmm0

@@Done:
        vzeroupper
end;

type
  TExpandStride = procedure(Source: PCardinal; Target: PByte; Row: PCardinal; Count, StrideBytes: Integer);

const
  ZeroRow: array[0..3] of Cardinal = (0, 0, 0, 0);

procedure ExpandByteUStride(Source: PCardinal; Target: PByte; Row: PCardinal; Count, StrideBytes: Integer);
asm
        .       NOFRAME
        mov     r10d, [rsp + 40]
        vmovdqu xmm4, [r8]

@@Loop:
        vpmovzxbd xmm0, dword ptr[rcx]
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [rdx], xmm0
        add     rdx, r10
        add     rcx, 4
        dec     r9d
        jnz     @@Loop
end;

procedure ExpandByteSStride(Source: PCardinal; Target: PByte; Row: PCardinal; Count, StrideBytes: Integer);
asm
        .       NOFRAME
        mov     r10d, [rsp + 40]
        vmovdqu xmm4, [r8]

@@Loop:
        vpmovsxbd xmm0, dword ptr[rcx]
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [rdx], xmm0
        add     rdx, r10
        add     rcx, 4
        dec     r9d
        jnz     @@Loop
end;

procedure ExpandShortUStride(Source: PCardinal; Target: PByte; Row: PCardinal; Count, StrideBytes: Integer);
asm
        .       NOFRAME
        mov     r10d, [rsp + 40]
        vmovdqu xmm4, [r8]

@@Loop:
        vpmovzxwd xmm0, qword ptr[rcx]
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [rdx], xmm0
        add     rdx, r10
        add     rcx, 8
        dec     r9d
        jnz     @@Loop
end;

procedure ExpandShortSStride(Source: PCardinal; Target: PByte; Row: PCardinal; Count, StrideBytes: Integer);
asm
        .       NOFRAME
        mov     r10d, [rsp + 40]
        vmovdqu xmm4, [r8]

@@Loop:
        vpmovsxwd xmm0, qword ptr[rcx]
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [rdx], xmm0
        add     rdx, r10
        add     rcx, 8
        dec     r9d
        jnz     @@Loop
end;

procedure ExpandPairUStride(Source: PCardinal; Target: PByte; Row: PCardinal; Count, StrideBytes: Integer);
asm
        .       NOFRAME
        mov     r10d, [rsp + 40]
        vmovdqu xmm4, [r8]

@@Loop:
        vmovd   xmm0, dword ptr[rcx]
        vpmovzxwd xmm0, xmm0
        vpshufd xmm0, xmm0, $44
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [rdx], xmm0
        add     rdx, r10
        add     rcx, 4
        dec     r9d
        jnz     @@Loop
end;

procedure ExpandPairSStride(Source: PCardinal; Target: PByte; Row: PCardinal; Count, StrideBytes: Integer);
asm
        .       NOFRAME
        mov     r10d, [rsp + 40]
        vmovdqu xmm4, [r8]

@@Loop:
        vmovd   xmm0, dword ptr[rcx]
        vpmovsxwd xmm0, xmm0
        vpshufd xmm0, xmm0, $44
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [rdx], xmm0
        add     rdx, r10
        add     rcx, 4
        dec     r9d
        jnz     @@Loop
end;

const
  TripleMask: array[Boolean, 0..3] of Cardinal = (
    ($FFFFFFFF, $FFFFFFFF, $FFFFFFFF, 0),
    ($FFFF, $FFFF, $FFFF, 0)
  );

// V3-16 packs two vectors into three words. Overlap the two loads
// inside those twelve bytes, then clear W before adding the row.
procedure ExpandTriple16(Source: PCardinal; Target: PByte; Row, Mask: PCardinal; Pairs, Stride: Integer);
asm
        .       NOFRAME
        vmovdqu xmm4, [r8]
        vmovdqu xmm3, [r9]
        mov     r10d, [rsp + 40]
        mov     r11d, [rsp + 48]
@@Loop:
        vpmovsxwd xmm0, qword ptr[rcx]
        vmovq   xmm1, qword ptr[rcx + 4]
        vpsrldq xmm1, xmm1, 2
        vpmovsxwd xmm1, xmm1
        vpand   xmm0, xmm0, xmm3
        vpand   xmm1, xmm1, xmm3
        vpaddd  xmm0, xmm0, xmm4
        vpaddd  xmm1, xmm1, xmm4
        vmovdqu [rdx], xmm0
        vmovdqu [rdx + r11], xmm1
        lea     rdx, [rdx + r11 * 2]
        add     rcx, 12
        dec     r10d
        jnz     @@Loop
end;

procedure ExpandTripleStride(Source: PCardinal; Target: PByte; Row: PCardinal; Count, StrideBytes: Integer);
asm
        .       NOFRAME
        mov     r10d, [rsp + 40]
        vmovdqu xmm4, [r8]

@@Loop:
        vmovq   xmm0, qword ptr[rcx]
        vpinsrd xmm0, xmm0, dword ptr[rcx + 8], 2
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [rdx], xmm0
        add     rdx, r10
        add     rcx, 12
        dec     r9d
        jnz     @@Loop
end;
{$ENDIF}

{ TPS2VIF }

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
type
  TPS2VIFPreparedWorker = class(TThread)
  private
    FOwner: TPS2VIF;
  protected
    procedure Execute; override;
  public
    constructor Create(Owner: TPS2VIF);
  end;

constructor TPS2VIFPreparedWorker.Create(Owner: TPS2VIF);
begin
  inherited Create(True);
  FOwner := Owner;
  FreeOnTerminate := False;
end;

procedure TPS2VIFPreparedWorker.Execute;
begin
  var Spins := 0;
  while not Terminated do
  begin
    if FOwner.PreparedPrefixPending then
    begin
      FOwner.PrepareHeldPrefix;
      Spins := 0;
      Continue;
    end;
    // A short active burst avoids waking the OS for every launch. Quiescent
    // periods park. Publish the sleeping flag before the last ready check,
    // so a submit concurrent with parking cannot lose the wake.
    if Spins < 512 then
    begin
      Inc(Spins);
      YieldProcessor;
      Continue;
    end;
    // Both sides need store-load ordering. On Win64 StoreShared is a plain MOV.
    TInterlocked.Exchange(FOwner.FPreparedSleeping, 1);
    if not Terminated and not FOwner.PreparedPrefixPending then
      FOwner.FPreparedWake.WaitFor(INFINITE);
    StoreShared(FOwner.FPreparedSleeping, 0);
    Spins := 0;
  end;
end;

function TPS2VIF.EnsurePreparedWorker: Boolean;
begin
  Result := FPreparedWorker <> nil;
  if Result or FPreparedWorkerFailed then
    Exit;
  try
    FPreparedWake := TEvent.Create(nil, False, False, '');
    FPreparedWorker := TPS2VIFPreparedWorker.Create(Self);
    FPreparedWorker.Start;
    Result := True;
  except
    FPreparedWorkerFailed := True;
    if FPreparedWorker <> nil then
    begin
      FPreparedWorker.Terminate;
      FPreparedWake.SetEvent;
      FreeAndNil(FPreparedWorker);
    end;
    FreeAndNil(FPreparedWake);
  end;
end;
{$ENDIF}

constructor TPS2VIF.Create(Index: Integer; VU: TPS2VUCore; GIF: TPS2GIF; Code, Data: PByte; CodeSize, DataSize: Cardinal);
begin
  inherited Create;
  FIndex := Index;
  FVU := VU;
  FGIF := GIF;
  FCode := Code;
  FData := Data;
  FCodeMask := CodeSize - 1;
  FDataMask := DataSize - 1;
  Reset;
end;

destructor TPS2VIF.Destroy;
begin
  CancelPreparedPrefix;
  if FPreparedWorker <> nil then
  begin
    FPreparedWorker.Terminate;
    FPreparedWake.SetEvent;
    FPreparedWorker.WaitFor;
    FPreparedWorker.Free;
  end;
  FPreparedWake.Free;
  FPreparedParser.Free;
  inherited;
end;

procedure TPS2VIF.Reset;
begin
  CancelPreparedPrefix;
  FPreparedHeldAt := -1;
  S := Default(TPS2VIFState);
  FDirectWords := 0;
end;

procedure TPS2VIF.LogStartVU(Address: Cardinal);
begin
  FGIF.TagLog.Add(Format('vif%d start vu at %x', [FIndex, Address]));
end;

procedure TPS2VIF.LogPath3Mask;
begin
  FGIF.TagLog.Add(Format('vif%d mskpath3 %d', [FIndex, Ord(S.Path3Masked)]));
end;

procedure TPS2VIF.LogUnpack(Cmd: Cardinal; Num, Addr: Integer; Imm: Cardinal);
begin
  FGIF.TagLog.Add(Format('vif%d unpack %.2x num %d addr %x usn %d cycle %.4x mask %.8x mode %d', [FIndex, Cmd, Num,
        Addr, (Imm shr 14) and 1, S.CYCLE, S.MASK, S.MODE]));
end;

procedure TPS2VIF.StartVU(Address: Cardinal);
begin
  if (FGIF <> nil) and (FGIF.TagLog <> nil) and (FGIF.TagLog.Count < 200000) then
    LogStartVU(Address);
  if FIndex = 1 then
  begin
    // Double buffering: TOP takes TOPS, the next TOPS the other buffer.
    S.TOP := S.TOPS;
    S.ITOP := S.ITOPS;
    S.DBF := not S.DBF;
    if S.DBF then
      S.TOPS := (S.BASE + S.OFST) and $3FF
    else
      S.TOPS := S.BASE and $3FF;
    FVU.VI[26] := S.TOP;
    FVU.VI[27] := S.ITOP;
  end
  else
  begin
    S.ITOP := S.ITOPS;
    FVU.VI[27] := S.ITOP;
  end;
  FVU.Start(Address);
  Inc(Starts);
  if CaptureUnfinished and (UnfinishedCapture = nil) then
  begin
    RunCapturing(Address);
    Exit;
  end;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if (FIndex = 1) and PS2VIFRuns and (FPreparedHeldAt >= 0) and (FDomain <> nil) and FDomain.Ahead then
    OfferPreparedPrefix(FPreparedHeldAt);
{$ENDIF}
  if (FIndex = 1) and (FGIF <> nil) and FGIF.Threaded and FGIF.DeferWork
    and (FGIF.TagLog = nil) then
    FVU.RunVIFProgram(Now)
  else
    FVU.RunProgram(Now, 4000000);
  if FVU.S.Running then
    NoteUnfinished(Address);
end;

// StartVU's run with the diagnostics capture (apart: no managed variables in
// StartVU).
procedure TPS2VIF.RunCapturing(Address: Cardinal);
begin
  // Code, data and VI as the program starts.
  var Before: TBytes;
  SetLength(Before, $8000 + 32 * 4);
  Move(FVU.Code^, Before[0], $4000);
  Move(FVU.Data^, Before[$4000], $4000);
  for var K := 0 to 31 do
    PCardinal(@Before[$8000 + K * 4])^ := FVU.VI[K];
  if FVU.RunTrace = nil then
    SetLength(FVU.RunTrace, 40000 * 16);
  FVU.RunTraceCount := 0;
  FVU.RunProgram(Now, 4000000);
  if FVU.S.Running then
  begin
    // Then the trace of the run's first pairs.
    var At := Length(Before);
    SetLength(Before, At + FVU.RunTraceCount * 32);
    if FVU.RunTraceCount > 0 then
      Move(FVU.RunTrace[0], Before[At], FVU.RunTraceCount * 32);
    UnfinishedCapture := Before;
    SetLength(UnfinishedCommands, Length(CommandRing) * 3);
    for var K := 0 to High(CommandRing) do
      for var J := 0 to 2 do
        UnfinishedCommands[K * 3 + J] := CommandRing[(CommandRingPos + K) and High(CommandRing)][J];
    FVU.RunTrace := nil;
    NoteUnfinished(Address);
  end;
end;

procedure TPS2VIF.NoteUnfinished(Address: Cardinal);
begin
  Inc(Unfinished);
  LastUnfinishedStart := Address;
  LastUnfinishedPC := FVU.S.TPC;
  for var K := 0 to 15 do
    LastUnfinishedVI[K] := FVU.VI[K];
end;

procedure TPS2VIF.FinishCommand;
begin
  S.Command := 0;
  S.Remaining := 0;
  if ((S.CODE and $80000000) <> 0) and ((S.ERR and 1) = 0) then
  begin
    // Interrupt bit (unless ERR.MII): INT now, and the VIF stalls on the
    // next command (VIS), except after MARK.
    S.STAT := S.STAT or $800;
    if ((S.CODE shr 24) and $7F) <> $07 then
      S.StallNext := True;
    if Assigned(FOnInterrupt) then
      FOnInterrupt();
  end;
end;

// VSS (STOP), VFS (force break) or VIS (interrupt bit).
function TPS2VIF.Stalled: Boolean;
begin
  Result := (S.STAT and $700) <> 0;
end;

// Whether the next word must wait: a stall in force, or one that begins at
// this command boundary (VIS after an interrupt bit, VSS after STOP).
function TPS2VIF.Blocked: Boolean;
begin
  if S.Remaining = 0 then
    if S.StallNext then
    begin
      S.StallNext := False;
      S.STAT := S.STAT or $400;
    end
    else if S.StopNext then
    begin
      S.StopNext := False;
      S.STAT := S.STAT or $100;
    end;
  Result := Stalled or S.WaitVU;
end;

function TPS2VIF.Now: Int64;
begin
  if FDomain <> nil then
    Result := FDomain.Now
  else if FScheduler <> nil then
    Result := FScheduler.Now
  else
    Result := 0;
end;

// Whether word W must wait: a stall, or a command that needs the VU idle
// (FLUSHE, FLUSH, FLUSHA, MSCAL, MSCALF, MSCNT, MPG) inside its busy window.
function TPS2VIF.Waits(W: Cardinal): Boolean;
begin
  if Blocked then
    Exit(True);
  Result := False;
  if (S.Remaining <> 0) or (FScheduler = nil) then
    Exit;
  case (W shr 24) and $7F of
    $10, $11, $13, $14, $15, $17, $4A:
      begin
        if Now >= FVU.S.BusyUntil then
          Exit;
        S.WaitVU := True;
        var Event := TPS2Event.VIF0;
        if FIndex = 1 then
          Event := TPS2Event.VIF1;
        if FDomain <> nil then
          FScheduler.ScheduleAt(Event, FVU.S.BusyUntil)
        else
          FScheduler.Schedule(Event, FVU.S.BusyUntil);
        Result := True;
      end;
  end;
end;

procedure TPS2VIF.Wake;
begin
  FDomain.Check;
  if S.WaitVU then
  begin
    S.WaitVU := False;
    Release;
  end;
end;

// The stalled VIF keeps W for later; False when it has no room.
function TPS2VIF.Hold(W: Cardinal): Boolean;
begin
  Result := S.HeldCount <= High(S.Held);
  if Result then
  begin
    S.Held[S.HeldCount] := W;
    Inc(S.HeldCount);
  end;
end;

// Waits has passed. A plain NOP cannot start a stall or call out.
// Read each next word after the preceding writes even for aliased input.
function TPS2VIF.ConsumePadding(Data: PCardinal; At, Limit: Integer; W: Cardinal): Integer;
begin
  Result := At;
  repeat
    Inc(Words);
    S.CODE := W;
    S.Command := 0;
    Inc(Result);
    if Result = Limit then
      Break;
    W := Data[Result];
  until W shr 24 <> 0;
end;

// After a stall cancel: the held words run until the VIF stalls again, then
// a channel waiting for room goes on.
procedure TPS2VIF.Release;
begin
  var Taken := 0;
  var RetryPrepared := False;
  var Observed := 0;
  while (Taken < S.HeldCount) and not Waits(S.Held[Taken]) do
  begin
    // Only revisit an immutable job at a complete command boundary, and
    // only after the worker has published further progress. Never wait.
    if RetryPrepared and (S.Remaining = 0) then
    begin
      var Published := LoadShared(FPrepared.Published);
      if Published <> Observed then
      begin
        Observed := Published;
        if ApplyPreparedPrefix(Taken) then
          Continue;
      end;
      RetryPrepared := (LoadShared(FPrepared.Status) in [PrepReady, PrepWorking, PrepDone])
        and (Taken < FPrepared.StartWord + FPrepared.Count);
      if RetryPrepared then
        OfferOwnerCheckpoint(Taken);
    end;
    // Inside an UNPACK nothing stalls before its last word: whole vectors of
    // the held words at once (as Feed takes them).
    if (S.Remaining > 1) and (S.Command >= $60) and not CaptureUnfinished and not Stalled and not S.WaitVU then
    begin
      var Run := UnpackRun(@S.Held[Taken], Min(S.HeldCount - Taken, Integer(S.Remaining) - 1));
      if Run > 0 then
      begin
        Inc(Taken, Run);
        Dec(S.Remaining, Run);
        Continue;
      end;
    end;
    var W := S.Held[Taken];
    // Keep every checkpoint opportunity while a preparation is live.
    if (W shr 24 = 0) and (S.Remaining = 0) and (FIndex = 1) and PS2VIFRuns and not RetryPrepared and not CaptureUnfinished then
    begin
      Taken := ConsumePadding(@S.Held[0], Taken, S.HeldCount, W);
      Continue;
    end;
    if (S.Remaining = 0) and ((W shr 24) and $70 = $60) then
    begin
      var Source := viHeldRun;
      if RetryPrepared then
        Source := viHeld;
      var Run := CompleteUnpackCommand(@S.Held[Taken], S.HeldCount - Taken, Source);
      if Run > 0 then
      begin
        Inc(Taken, Run);
        Continue;
      end;
    end;
    Inc(Taken);
    if (FIndex = 1) and (S.Remaining = 0) and (((W shr 24) and $7F) in [$14, $15, $17]) then
    begin
      var Previous := FPreparedHeldAt;
      FPreparedHeldAt := Taken;
      try
        ProcessWord(W);
      finally
        FPreparedHeldAt := Previous;
      end;
      Observed := LoadShared(FPrepared.Published);
      ApplyPreparedPrefix(Taken);
      RetryPrepared := (LoadShared(FPrepared.Status) in [PrepReady, PrepWorking, PrepDone])
        and (Taken < FPrepared.StartWord + FPrepared.Count);
    end
    else
      ProcessWord(W);
  end;
  if FIndex = 1 then
    CancelPreparedPrefix;
  if Taken > 0 then
  begin
    Dec(S.HeldCount, Taken);
    if S.HeldCount > 0 then
      Move(S.Held[Taken], S.Held[0], S.HeldCount * SizeOf(Cardinal));
  end;
  if Assigned(FOnResume) then
    FOnResume();
  OfferWaitingPrefix;
end;

// STCYCL write length; 0 stands for 256.
function CycleWL(Cycle: Cardinal): Integer; inline;
begin
  Result := Integer((Cycle shr 8) and $FF);
  if Result = 0 then
    Result := 256;
end;

function UnpackWordsFor(Cmd: Cardinal; Num, CL, WL: Integer): Integer;
begin
  // Data words of an UNPACK: vectors actually read from the stream.
  var VN := Integer((Cmd shr 2) and 3);
  var VL := Integer(Cmd and 3);
  var Bits: Integer;
  if VL = 3 then
    Bits := 16
  else
    Bits := (32 shr VL) * (VN + 1);
  var Vectors := Num;
  if (WL > CL) and (CL > 0) then
  begin
    // Fill mode: only CL of every WL vectors come from the stream.
    Vectors := (Num div WL) * CL + Min(Num mod WL, CL);
  end;
  Result := (Vectors * Bits + 31) div 32;
end;

// Only the domain publishes/cancels/consumes; the preparation worker claims. A
// cancelled working slot cannot be reused until the EE has left it.
procedure TPS2VIF.CancelPreparedPrefix;
begin
  while True do
  begin
    var Status := LoadShared(FPrepared.Status);
    case Status of
      PrepIdle, PrepCancelled:
        Exit;
      PrepReady, PrepDone:
        if TInterlocked.CompareExchange(FPrepared.Status, PrepIdle, Status) = Status then
          Exit;
      PrepWorking:
        if TInterlocked.CompareExchange(FPrepared.Status, PrepCancelled, PrepWorking) = PrepWorking then
          Exit;
    end;
  end;
end;

// The actual held words after MSCAL; only complete commands without an IRQ,
// VU/GIF dependency or a read of old VU RAM can be prepared out of order.
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
function TPS2VIF.PreparedPrefixLength(StartWord: Integer): Integer;
begin
  Result := 0;
  if (StartWord < 0) or (S.HeldCount - StartWord < 32) then
    Exit;
  // A local UNPACK either stops the scan (mode, cycle or short input)
  // or skips a fixed number of words per vector. Neither can start a
  // worker job. Only decode setup and count vectors if another format
  // could actually use the worker.
  var At := StartWord;
  while At < S.HeldCount do
  begin
    var W := S.Held[At];
    var Cmd := W shr 24;
    Inc(At);
    case Cmd of
      $00..$05, $07:
        Continue;
      $60:
        begin
          if ((W shr 16) and $FF) <> 1 then
            Break;
          Inc(At);
        end;
      $68, $6C, $6E:
        begin
          var Num := Integer((W shr 16) and $FF);
          if Num = 0 then
            Exit; // 256 vectors cannot fit in the held FIFO.
          if Cmd = $6C then
            Inc(At, Num * 4)
          else if Cmd = $68 then
            Inc(At, Num * 3)
          else
            Inc(At, Num);
        end;
      $20, $30, $31, $61..$67, $69..$6B, $6D, $6F:
        Break;
    else
      Exit;
    end;
  end;
  if At >= S.HeldCount then
    Exit;
  At := StartWord;
  var Cycle := S.CYCLE;
  var Mode := S.MODE;
  var Vectors := 0;
  var NeedsWorker := False;
  while At < S.HeldCount do
  begin
    var W := S.Held[At];
    if (W and $80000000) <> 0 then
      Break;
    var Cmd := (W shr 24) and $7F;
    var Imm := W and $FFFF;
    var Need := 0;
    var Num := 0;
    case Cmd of
      $00, $02, $03, $04, $07: ;
      $01: Cycle := Imm;
      $05: Mode := Imm and 3;
      $20: Need := 1;
      $30, $31: Need := 4;
      $60..$6F:
        begin
          var CL := Integer(Cycle and $FF);
          var WL := CycleWL(Cycle);
          if (Mode <> 0) or (CL = 0) or (CL <> WL) or (((Cmd and 3) = 3) and ((Cmd and $F) <> $F)) then
            Break;
          Num := Integer((W shr 16) and $FF);
          if Num = 0 then
            Num := 256;
          Need := UnpackWordsFor(Cmd, Num, CL, WL);
        end;
    else
      Break;
    end;
    if Need > S.HeldCount - At - 1 then
      Break;
    // Release can write these formats straight from the held words.
    // Avoid copying the FIFO and waking a worker just to copy them back.
    if (Num > 0) and not (Cmd in [$68, $6C, $6E]) and not ((Cmd = $60) and (Num = 1)) then
      NeedsWorker := True;
    Inc(At, Need + 1);
    Inc(Vectors, Num);
  end;
  if NeedsWorker and (At - StartWord >= 32) and (Vectors >= 8) then
    Result := At - StartWord;
end;
{$ENDIF}

// DMA may have appended further held words while the preparation worker
// was decoding its immutable input. Every previously held word must still
// match; the new suffix remains owned by Release and is not prepared here.
function TPS2VIF.PreparedFIFOContains(const Current: TPS2VIFState): Boolean;
begin
  var OldCount := FPrepared.Before.HeldCount;
  Result := False;
  if (OldCount < 0) or (Current.HeldCount < OldCount) or (Current.HeldCount > Length(Current.Held)) then
    Exit;
  var Bytes: NativeUInt := NativeUInt(OldCount) * SizeOf(Cardinal);
  if OldCount = Current.HeldCount then
    Bytes := SizeOf(Current) - (NativeUInt(@Current.Held) - NativeUInt(@Current));
  Result := CompareMem(@FPrepared.Before.Held[0], @Current.Held[0], Bytes);
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
function TPS2VIF.PreparedMatches(StartWord: Integer; const Before: TPS2VIFState): Boolean;
begin
  var StateBytes := NativeUInt(@Before.Held) - NativeUInt(@Before);
  Result := (LoadShared(FPrepared.Status) in [PrepReady, PrepWorking, PrepDone])
    and (StartWord = FPrepared.StartWord) and (StartWord >= 0)
    and (FPrepared.Count <= S.HeldCount - StartWord)
    and CompareMem(@Before, @FPrepared.Before, StateBytes) and PreparedFIFOContains(Before);
end;

procedure TPS2VIF.PublishPreparedPrefix;
begin
  // Pair with the worker parking before its final status check.
  StoreShared(FPrepared.OwnerStatus, PrepIdle);
  TInterlocked.Exchange(FPrepared.Status, PrepReady);
  if (FPreparedWake <> nil) and (LoadShared(FPreparedSleeping) <> 0) then
    FPreparedWake.SetEvent;
end;

// Only an unclaimed or completed job can grow its immutable snapshot.
// A completed prefix keeps all of its ordered writes and checkpoints;
// the next claim starts exactly at its last decoder boundary.
procedure TPS2VIF.ExtendPreparedPrefix(StartWord: Integer; const Before: TPS2VIFState);
begin
  if Before.HeldCount <= FPrepared.Before.HeldCount then
    Exit;
  if CaptureUnfinished or ((FGIF <> nil) and (FGIF.TagLog <> nil)) then
    Exit;
  var Status := LoadShared(FPrepared.Status);
  if not (Status in [PrepReady, PrepDone]) then
    Exit;
  var Count := PreparedPrefixLength(StartWord);
  if Count <= FPrepared.Count then
    Exit;
  if TInterlocked.CompareExchange(FPrepared.Status, PrepIdle, Status) <> Status then
    Exit; // The worker claimed the earlier ready prefix.
  if Status = PrepDone then
    FPrepared.ResumeCount := FPrepared.Count;
  Move(Before, FPrepared.Before, SizeOf(Before));
  FPrepared.Count := Count;
  PublishPreparedPrefix;
end;

procedure TPS2VIF.OfferPreparedPrefix(StartWord: Integer; Waiting: Boolean);
begin
  // Only the domain can publish a job. An idle slot needs no match or
  // cancellation, so reject short or bulk-only input before copying it.
  var Count := -1;
  if LoadShared(FPrepared.Status) = PrepIdle then
  begin
    Count := PreparedPrefixLength(StartWord);
    if Count = 0 then
      Exit;
  end;
  var Before: TPS2VIFState;
  Move(S, Before, SizeOf(Before));
  if Waiting then
  begin
    // Predict the launch's double-buffer switch for this snapshot only.
    Before.WaitVU := False;
    Before.CODE := Before.Held[0];
    Before.TOP := Before.TOPS;
    Before.ITOP := Before.ITOPS;
    Before.DBF := not Before.DBF;
    if Before.DBF then
      Before.TOPS := (Before.BASE + Before.OFST) and $3FF
    else
      Before.TOPS := Before.BASE and $3FF;
  end;
  // The no-IRQ launch's FinishCommand (after RunProgram) clears these.
  Before.Command := 0;
  Before.Remaining := 0;
  // The domain never waits for a previously claimed job; keep a matching
  // earlier preparation alive through the actual launch instead.
  if PreparedMatches(StartWord, Before) then
  begin
    ExtendPreparedPrefix(StartWord, Before);
    Exit;
  end;
  CancelPreparedPrefix;
  if (LoadShared(FPrepared.Status) <> PrepIdle) or (FIndex <> 1) or (FDataMask <> $3FFF)
    or (FCodeMask <> $3FFF) or (FData = nil) or CaptureUnfinished or Stalled
    or Before.StallNext or Before.StopNext or Before.WaitVU or ((Before.CODE and $80000000) <> 0) then
    Exit;
  if (NativeUInt(FData) < NativeUInt(Self) + NativeUInt(InstanceSize))
    and (NativeUInt(Self) < NativeUInt(FData) + FDataMask + 1) then
    Exit;
  if (FGIF <> nil) and (FGIF.TagLog <> nil) then
    Exit;
  if Count < 0 then
  begin
    Count := PreparedPrefixLength(StartWord);
    if Count = 0 then
      Exit;
  end;
  if (FDomain <> nil) and not EnsurePreparedWorker then
    Exit;
  FPrepared.StartWord := StartWord;
  FPrepared.ResumeCount := 0;
  StoreShared(FPrepared.Published, 0);
  FPrepared.Count := Count;
  // Both offers copy the live held FIFO before changing decoder fields.
  // Its immutable snapshot is also the worker's exact input.
  Assert((Before.HeldCount = S.HeldCount) and CompareMem(@Before.Held[0], @S.Held[0], SizeOf(S.Held)));
  Move(Before, FPrepared.Before, SizeOf(Before));
  PublishPreparedPrefix;
end;
{$ENDIF}

// As soon as a waiting MSCAL has enough complete independent commands
// behind it, start preparing that immutable prefix. More held words may
// arrive before the actual launch; neither the worker's input nor the
// later verification of the original decoder state changes.
procedure TPS2VIF.OfferWaitingPrefix;
begin
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  if (FIndex <> 1) or not PS2VIFRuns or (FDomain = nil) or not FDomain.Ahead
    or not S.WaitVU or (S.Remaining <> 0) or (S.HeldCount < 33)
    or Stalled or S.StallNext or S.StopNext or CaptureUnfinished then
    Exit;
  var W := S.Held[0];
  if ((W and $80000000) <> 0) or not (((W shr 24) and $7F) in [$14, $15, $17]) then
    Exit;
  OfferPreparedPrefix(1, True);
{$ENDIF}
end;

// The owner already retired these complete commands in order. Publish
// its exact decoder state once, without waiting for a previous checkpoint.
procedure TPS2VIF.OfferOwnerCheckpoint(Taken: Integer);
begin
  if (LoadShared(FPrepared.OwnerStatus) <> PrepIdle) or
    not (LoadShared(FPrepared.Status) in [PrepReady, PrepWorking]) then
    Exit;
  var Consumed := Taken - FPrepared.StartWord;
  if (Consumed <= 0) or (Consumed >= FPrepared.Count) or (S.Remaining <> 0) or
    CaptureUnfinished or Stalled or S.WaitVU or S.StallNext or S.StopNext then
    Exit;
  var Published := LoadShared(FPrepared.Published);
  if (Published > 0) and (FPrepared.Checkpoints[Published - 1].Count >= Consumed) then
    Exit;
  var StateBytes := NativeUInt(@S.Held) - NativeUInt(@S);
  if (FPrepared.Count > S.HeldCount - FPrepared.StartWord) or
    not PreparedFIFOContains(S) then
    Exit;
  FPrepared.OwnerCount := Consumed;
  Move(S, FPrepared.OwnerAfter[0], StateBytes);
  StoreShared(FPrepared.OwnerStatus, PrepReady);
end;

function TPS2VIF.PreparedPrefixPending: Boolean;
begin
  Result := LoadShared(FPrepared.Status) = PrepReady;
end;

// Runs on the preparation worker. Use the original VIF decoder
// against private RAM, retaining the vector writes in command order (even
// if two commands write the same vector). This parser has no VU or GIF.
procedure TPS2VIF.PrepareHeldPrefix;

  // The private decoder writes directly into the unpublished suffix of
  // Values. Record the real guest addresses and split only at RAM wrap.
  function AppendVectors(Addr, Num: Integer): Boolean;
  begin
    Result := False;
    if (Num < 0) or (FPrepared.VectorCount + Num > Length(FPrepared.Values)) then
      Exit;
    while Num > 0 do
    begin
      if FPrepared.SpanCount >= Length(FPrepared.Spans) then
        Exit;
      var Offset := (Cardinal(Addr) * 16) and FDataMask;
      var Count := Min(Num, Integer((FDataMask + 1 - Offset) div 16));
      var Index := FPrepared.VectorCount;
      var Span := FPrepared.SpanCount;
      FPrepared.Spans[Span].Offset := Offset;
      FPrepared.Spans[Span].First := Index;
      FPrepared.Spans[Span].Count := Count;
      Inc(FPrepared.SpanCount);
      Inc(FPrepared.VectorCount, Count);
      Inc(Addr, Count);
      Dec(Num, Count);
    end;
    Result := True;
  end;

begin
  if TInterlocked.CompareExchange(FPrepared.Status, PrepWorking, PrepReady) <> PrepReady then
    Exit;
  var Success: Boolean;
  try
    if FPreparedParser = nil then
      FPreparedParser := TPS2VIF.Create(1, nil, nil, nil, @FPrepared.Values[0], FCodeMask + 1, FDataMask + 1);
    var Parser := FPreparedParser;
    var StateBytes := NativeUInt(@Parser.S.Held) - NativeUInt(@Parser.S);
    // Prepared commands use ProcessWord, never the private parser's FIFO.
    var Input: PCardinal := @FPrepared.Before.Held[FPrepared.StartWord];
    var At := FPrepared.ResumeCount;
    var Published := 0;
    if At = 0 then
    begin
      Move(FPrepared.Before, Parser.S, StateBytes);
      FPrepared.VectorCount := 0;
      FPrepared.SpanCount := 0;
    end
    else
    begin
      Published := LoadShared(FPrepared.Published);
      if (Published <= 0) or (Published > Length(FPrepared.Checkpoints)) or
        (FPrepared.Checkpoints[Published - 1].Count <> At) or (At >= FPrepared.Count) then
        raise EInvalidOpException.Create('Invalid VIF prepared continuation');
      Move(FPrepared.Checkpoints[Published - 1].After[0], Parser.S, StateBytes);
    end;
    Parser.Words := At;
    // Independent commands do not change the held FIFO. Checkpoints need
    // only the decoder state preceding that unchanged portion of S.
    Assert(StateBytes <= SizeOf(FPrepared.Checkpoints[0].After));
    var Valid := True;
    while At < FPrepared.Count do
    begin
      // A cancelled job owns its slot until it leaves. No remaining
      // private command can be consumed by the domain after cancellation.
      if LoadShared(FPrepared.Status) = PrepCancelled then
        Break;
      if (LoadShared(FPrepared.OwnerStatus) = PrepReady) and
        (TInterlocked.CompareExchange(FPrepared.OwnerStatus, PrepWorking, PrepReady) = PrepReady) then
      begin
        var OwnerCount := FPrepared.OwnerCount;
        if (OwnerCount > At) and (OwnerCount < FPrepared.Count) then
        begin
          // The owner already made these RAM writes. Skip their private
          // decode and publish the exact boundary without adding spans.
          Move(FPrepared.OwnerAfter[0], Parser.S, StateBytes);
          Assert(Parser.S.Remaining = 0);
          At := OwnerCount;
          Parser.Words := At;
          var Checkpoint: PPS2VIFPreparedCheckpoint := @FPrepared.Checkpoints[Published];
          Checkpoint.Count := At;
          Checkpoint.SpanCount := FPrepared.SpanCount;
          Move(Parser.S, Checkpoint.After, StateBytes);
          Inc(Published);
          StoreShared(FPrepared.Published, Published);
        end;
        StoreShared(FPrepared.OwnerStatus, PrepIdle);
      end;
      var W := Input[At];
      Inc(At);
      Parser.ProcessWord(W);
      var Cmd := (W shr 24) and $7F;
      var Addr := Parser.S.UnpackAddr;
      if Cmd >= $60 then
      begin
        var CL := Integer(Parser.S.CYCLE and $FF);
        var Num := Integer(Parser.S.NUM);
        // No destination is read and every vector increments the address
        // by one. Recheck the entire bounded destination before decoding.
        if ((Cmd and $10) <> 0) or (Parser.S.MODE <> 0) or (CL = 0) or (CL <> CycleWL(Parser.S.CYCLE))
          or (Num <= 0) or (Num > Length(FPrepared.Values) - FPrepared.VectorCount) then
        begin
          Valid := False;
          Break;
        end;
        Parser.S.UnpackAddr := FPrepared.VectorCount;
      end;
      var Need := Parser.S.Remaining;
      if (Need < 0) or (Need > FPrepared.Count - At) then
      begin
        Valid := False;
        Break;
      end;
      var Past := At + Need;
      // The private job already proved independent unmasked equal-cycle
      // commands. Whole-word vectors can include the original final word.
      if (Cmd in [$60, $64, $65, $68, $6C, $6D, $6E]) and (Need > 0) then
      begin
        var Run := Parser.UnpackRun(@Input[At], Need);
        if Run > 0 then
        begin
          Inc(At, Run);
          Dec(Parser.S.Remaining, Run);
          if Parser.S.Remaining = 0 then
            Parser.FinishCommand;
        end;
      end;
      while At < Past do
      begin
        // As Release: use the existing complete-vector unpacker, leaving
        // the command's final data word to the original ProcessWord.
        if (Cmd >= $60) and (Parser.S.Remaining > 1) then
        begin
          var Run := Parser.UnpackRun(@Input[At], Min(Past - At, Parser.S.Remaining - 1));
          if Run > 0 then
          begin
            Inc(At, Run);
            Dec(Parser.S.Remaining, Run);
            Continue;
          end;
        end;
        Parser.ProcessWord(Input[At]);
        Inc(At);
      end;
      if Cmd >= $60 then
      begin
        var Num := Parser.S.UnpackCount;
        if (Num <> Integer(Parser.S.NUM)) or (Parser.S.UnpackAddr <> FPrepared.VectorCount + Num) then
        begin
          Valid := False;
          Break;
        end;
        // Restore the exact original guest decoder address before publishing.
        Parser.S.UnpackAddr := Addr + Num;
        if not AppendVectors(Addr, Num) then
        begin
          Valid := False;
          Break;
        end;
      end;
      if (FPrepared.VectorCount > 0) and (Parser.S.Remaining = 0) and (Parser.Words = At) then
      begin
        var Checkpoint: PPS2VIFPreparedCheckpoint := @FPrepared.Checkpoints[Published];
        Checkpoint.Count := At;
        Checkpoint.SpanCount := FPrepared.SpanCount;
        Move(Parser.S, Checkpoint.After, StateBytes);
        Inc(Published);
        StoreShared(FPrepared.Published, Published);
      end;
    end;
    Success := Valid and (At = FPrepared.Count) and (Parser.S.Remaining = 0) and (Parser.Words = FPrepared.Count)
      and (FPrepared.VectorCount > 0) and (Published > 0) and (FPrepared.Checkpoints[Published - 1].Count = FPrepared.Count);
  except
    // A private preparation is optional: the original parser still runs.
    Success := False;
  end;
  if Success and (TInterlocked.CompareExchange(FPrepared.Status, PrepDone, PrepWorking) = PrepWorking) then
    Exit;
  StoreShared(FPrepared.Status, PrepIdle);
end;

// Back on the domain, after MSCAL has actually finished. Only consume a
// completed job at its exact FIFO position and with the live state/bytes it
// used. Otherwise let Release take the ordinary path without waiting.
function TPS2VIF.ApplyPreparedPrefix(var Taken: Integer): Boolean;
begin
  Result := False;
  var Status := LoadShared(FPrepared.Status);
  if not (Status in [PrepReady, PrepWorking, PrepDone]) or (Taken < FPrepared.StartWord) then
    Exit;
  var Consumed := Taken - FPrepared.StartWord;
  if Consumed >= FPrepared.Count then
  begin
    CancelPreparedPrefix;
    Exit;
  end;
  var StateBytes := NativeUInt(@S.Held) - NativeUInt(@S);
  // The held FIFO is not compacted until Release leaves. The original
  // offer and every later checkpoint must still refer to the old prefix;
  // later appended words will be processed by the original decoder.
  if (FPrepared.Count > S.HeldCount - FPrepared.StartWord) or
    not PreparedFIFOContains(S) or
    ((Consumed = 0) and not CompareMem(@FPrepared.Before, @S, StateBytes)) then
  begin
    CancelPreparedPrefix;
    Exit;
  end;
  Status := LoadShared(FPrepared.Status);
  if (Status = PrepReady) and (FPrepared.ResumeCount = 0) then
    Exit;
  var Published := LoadShared(FPrepared.Published);
  if not (Status in [PrepReady, PrepWorking, PrepDone]) or (Published > Length(FPrepared.Checkpoints)) then
  begin
    CancelPreparedPrefix;
    Exit;
  end;
  if Published <= 0 then
    Exit;
  var Checkpoint: PPS2VIFPreparedCheckpoint := @FPrepared.Checkpoints[Published - 1];
  var Count := Checkpoint.Count;
  var SpanCount := Checkpoint.SpanCount;
  if Count <= Consumed then
    Exit; // The worker has not yet reached a later command.
  // A published checkpoint and all preceding spans are immutable. If the
  // owner ran some original commands itself, require their exact terminal
  // local state before using only the subsequent predicted writes.
  var FirstSpan := 0;
  if Consumed <> 0 then
  begin
    var K := 0;
    while FPrepared.Checkpoints[K].Count < Consumed do
      Inc(K);
    var Before: PPS2VIFPreparedCheckpoint := @FPrepared.Checkpoints[K];
    if (Before.Count <> Consumed) or not CompareMem(@Before.After[0], @S, StateBytes) then
    begin
      CancelPreparedPrefix;
      Exit;
    end;
    FirstSpan := Before.SpanCount;
  end;
  Assert((Status <> PrepDone) or (Count = FPrepared.Count));
  for var K := FirstSpan to SpanCount - 1 do
  begin
    var Span := FPrepared.Spans[K];
    Move(FPrepared.Values[Span.First], (FData + Span.Offset)^, Span.Count * SizeOf(TPS2Reg128));
  end;
  Move(Checkpoint.After[0], S, StateBytes);
  Inc(Taken, Count - Consumed);
  Inc(Words, Count - Consumed);
  Result := True;
  if Count = FPrepared.Count then
    CancelPreparedPrefix;
end;


procedure TPS2VIF.StartCommand(W: Cardinal);
begin
  if CaptureUnfinished then
  begin
    CommandRing[CommandRingPos and High(CommandRing)][0] := W;
    CommandRing[CommandRingPos and High(CommandRing)][1] := S.TOPS or (S.MODE shl 12);
    CommandRing[CommandRingPos and High(CommandRing)][2] := $FFFFFFFF;
    Inc(CommandRingPos);
  end;
  S.CODE := W;
  var Cmd := (W shr 24) and $7F;
  var Imm := W and $FFFF;
  var Num := Integer((W shr 16) and $FF);
  S.Command := Cmd;
  S.Remaining := 0;
  case Cmd of
    $00:
      ;
    $01:
      S.CYCLE := Imm;
    $02:
      begin
        S.OFST := Imm and $3FF;
        S.DBF := False;
        S.TOPS := S.BASE;
      end;
    $03:
      S.BASE := Imm and $3FF;
    $04:
      S.ITOPS := Imm and $3FF;
    $05:
      S.MODE := Imm and 3;
    $06:
      begin
        S.Path3Masked := (Imm and $8000) <> 0;
        if FGIF <> nil then
        begin
          if (FGIF.TagLog <> nil) and (FGIF.TagLog.Count < 200000) then
            LogPath3Mask;
          FGIF.SetPath3Mask(S.Path3Masked);
        end;
      end;
    $07:
      begin
        S.MARK := Imm;
        S.STAT := S.STAT or $40;
      end;
    $10, $11, $13:
      ;
    $14, $15:
      StartVU((Imm * 8) and FCodeMask);
    $17:
      StartVU(FVU.S.TPC);
    $20:
      S.Remaining := 1;
    $30, $31:
      S.Remaining := 4;
    $4A:
      begin
        if Num = 0 then
          Num := 256;
        S.MPGAddr := (Imm * 8) and FCodeMask;
        S.Remaining := Num * 2;
      end;
    $50, $51:
      begin
        var Q := Integer(Imm);
        if Q = 0 then
          Q := 65536;
        S.Remaining := Q * 4;
        FDirectWords := 0;
      end;
    $60..$7F:
      begin
        if Num = 0 then
          Num := 256;
        S.NUM := Cardinal(Num);
        var Addr := Integer(Imm and $3FF);
        if (FIndex = 1) and ((Imm and $8000) <> 0) then
          Inc(Addr, Integer(S.TOPS));
        S.UnpackAddr := Addr;
        if (FGIF <> nil) and (FGIF.TagLog <> nil) and (FGIF.TagLog.Count < 200000) then
          LogUnpack(Cmd, Num, Addr, Imm);
        if CaptureUnfinished then
          CommandRing[(CommandRingPos - 1) and High(CommandRing)][2] := Cardinal(Addr);
        S.UnpackCount := 0;
        S.CycleIndex := 0;
        S.CycleWritten := 0;
        S.UnpackBits := 0;
        S.UnpackBitCount := 0;
        var CL := Integer(S.CYCLE and $FF);
        var WL := CycleWL(S.CYCLE);
        S.Remaining := UnpackWordsFor(Cmd, Num, CL, WL);
        if S.Remaining = 0 then
          FinishCommand;
      end;
  end;
  if S.Remaining = 0 then
    FinishCommand;
end;

procedure TPS2VIF.WriteVector(const V: TPS2Reg128);
begin
  var CL := Integer(S.CYCLE and $FF);
  var WL := CycleWL(S.CYCLE);
  var P := PPS2Reg128(FData + ((Cardinal(S.UnpackAddr) * 16) and FDataMask));
  if ((S.Command and $10) = 0) and (S.MODE = 0) then
  begin
    // No mask, no row: the data as it is (by words: V was written so).
    P.UW[0] := V.UW[0];
    P.UW[1] := V.UW[1];
    P.UW[2] := V.UW[2];
    P.UW[3] := V.UW[3];
  end
  else
    WriteMasked(V, P);
  Inc(S.UnpackCount);
  Inc(S.CycleWritten);
  // Write cycle: after WL writes, skip CL - WL vectors (or none in fill mode).
  if (WL > 0) and (S.CycleWritten >= WL) then
  begin
    S.CycleWritten := 0;
    if CL > WL then
      Inc(S.UnpackAddr, CL - WL + 1)
    else
      Inc(S.UnpackAddr);
  end
  else
    Inc(S.UnpackAddr);
end;

procedure TPS2VIF.WriteMasked(const V: TPS2Reg128; P: PPS2Reg128);
begin
  // (Word by word: V was written so, and each field's value depends on its
  // own only.)
  var Row := Min(S.CycleWritten, 3);
  // The mask bits of this row (none: every field takes the data).
  var Bits: Cardinal := 0;
  if (S.Command and $10) <> 0 then
    Bits := (S.MASK shr (Row * 8)) and $FF;
  var Mode := S.MODE;
  for var K := 0 to 3 do
  begin
    var W := V.UW[K];
    case (Bits shr (K * 2)) and 3 of
      0:
        case Mode of
          1:
            W := Cardinal(UInt64(W) + S.Row[K]);
          2:
            begin
              W := Cardinal(UInt64(W) + S.Row[K]);
              S.Row[K] := W;
            end;
          // Mode 3 keeps the data and loads it into the row.
            3:
            S.Row[K] := W;
        end;
      1:
        W := S.Row[K];
      2:
        W := S.Col[Row];
    else
      W := P.UW[K];
    end;
    P.UW[K] := W;
  end;
end;

// Both callers validate the full input, mask and non-wrapping destination.
procedure TPS2VIF.WriteContiguous(Data: PCardinal; Target: PPS2Reg128; Kind, Mask: Cardinal; N, WordsPerVector: Integer);
begin
  var Unsigned := (S.CODE and $4000) <> 0;
  case Kind of
    $0:
      begin
        // A single S-32 vector repeats its word in all four lanes.
        var Pair := UInt64(Data^) or (UInt64(Data^) shl 32);
        Target.Lo := Pair;
        Target.Hi := Pair;
        Inc(Data);
      end;
    $C:
      Move(Data^, Target^, N * 16);
    $8:
      begin
        var W: Cardinal := 0;
        if Mask <> 0 then
          W := S.Row[3];
        for var I := 0 to N - 1 do
        begin
          Target.UW[0] := Data[0];
          Target.UW[1] := Data[1];
          Target.UW[2] := Data[2];
          Target.UW[3] := W;
          Inc(Data, 3);
          Inc(Target);
        end;
      end;
    $5:
      begin
        var R2 := S.Row[2];
        var R3 := S.Row[3];
        if Mask and $30 = $20 then
          R2 := S.Col[0];
        if Mask and $C0 = $80 then
          R3 := S.Col[0];
        for var I := 0 to N - 1 do
        begin
          if Unsigned then
          begin
            Target.UW[0] := PWord(Data)[0];
            Target.UW[1] := PWord(Data)[1];
          end
          else
          begin
            Target.SW[0] := PSmallInt(Data)[0];
            Target.SW[1] := PSmallInt(Data)[1];
          end;
          // V2 repeats X and Y wherever the mask selects input data.
          if Mask and $30 = 0 then
            R2 := Target.UW[0];
          if Mask and $C0 = 0 then
            R3 := Target.UW[1];
          Target.UW[2] := R2;
          Target.UW[3] := R3;
          Inc(Data);
          Inc(Target);
        end;
      end;
    $E:
      begin
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
        // The entire source and destination ranges are disjoint here.
        if (FIndex = 1) and (N >= 8) and PS2VectorAVX2 then
        begin
          if Unsigned then
            ExpandBytesRow(Data, PByte(Target), @ZeroRow[0], N)
          else
            ExpandByteSStride(Data, PByte(Target), @ZeroRow[0], N, 16);
          Exit;
        end;
{$ENDIF}
        for var I := 0 to N - 1 do
        begin
          if Unsigned then
          begin
            Target.UW[0] := PByte(Data)[0];
            Target.UW[1] := PByte(Data)[1];
            Target.UW[2] := PByte(Data)[2];
            Target.UW[3] := PByte(Data)[3];
          end
          else
          begin
            Target.SW[0] := PShortInt(Data)[0];
            Target.SW[1] := PShortInt(Data)[1];
            Target.SW[2] := PShortInt(Data)[2];
            Target.SW[3] := PShortInt(Data)[3];
          end;
          Inc(Data);
          Inc(Target);
        end;
      end;
  end;
  // For 32-bit elements the last vector remains in UnpackWords as usual.
  if (Kind and 3) = 0 then
  begin
    if Kind = $C then
      Inc(Data, N * WordsPerVector);
    Dec(Data, WordsPerVector);
    for var K := 0 to WordsPerVector - 1 do
      S.UnpackWords[K] := Data[K];
  end;
end;

// Whole vectors in a contiguous part of VU memory, with no row arithmetic
// and either no mask or a fixed row in z/w. No callback observes progress
// within the run: update the write-cycle counters once for all its vectors.
function TPS2VIF.UnpackContiguous(Data: PCardinal; Count, WordsPerVector: Integer): Integer;
begin
  Result := 0;
  var Kind := S.Command and $F;
  var WL := CycleWL(S.CYCLE);
  var Mask: Cardinal := 0;
  if (S.Command and $10) <> 0 then
  begin
    Mask := S.MASK and $FF;
    // Only mask rows actually selected by this write cycle need agree.
    for var Row := 1 to Min(WL - 1, 3) do
      if ((S.MASK shr (Row * 8)) and $FF) <> Mask then
        Exit;
  end;
  case Kind of
    $C, $E:
      if Mask <> 0 then
        Exit;
    $5:
      if Mask <> $50 then
      begin
        // X and Y take the data. A protected field or a changing column
        // needs the ordinary per-vector mask lookup.
        if (FIndex <> 1) or (S.Command <> $75) or (FDataMask <> $3FFF) or ((Mask and $F) <> 0)
          or ((Mask and $30) = $30) or ((Mask and $C0) = $C0) then
          Exit;
        if ((Mask and $30) = $20) or ((Mask and $C0) = $80) then
          for var I := 1 to Min(WL - 1, 3) do
            if S.Col[I] <> S.Col[0] then
              Exit;
      end;
    $8:
      if (Mask <> 0) and (Mask <> $40) then
        Exit;
  else
    Exit;
  end;
  if (S.CycleWritten < 0) or (S.CycleWritten >= WL) then
    Exit;
  var N := Min(Count div WordsPerVector, Integer(S.NUM) - S.UnpackCount);
  if N < 2 then
    Exit;
  var At := (Cardinal(S.UnpackAddr) * 16) and FDataMask;
  if Cardinal(N * 16) > FDataMask + 1 - At then
    Exit;
  var Target := PPS2Reg128(FData + At);
  // Preserve the word-at-a-time semantics when source and destination alias.
  var SourceEnd := NativeUInt(Data) + NativeUInt(N * WordsPerVector * 4);
  var TargetEnd := NativeUInt(Target) + NativeUInt(N * 16);
  if (NativeUInt(Data) < TargetEnd) and (NativeUInt(Target) < SourceEnd) then
    Exit;
  if (Kind = $5) and (Mask <> $50) then
  begin
    var Owner := NativeUInt(Self);
    var Past := Owner + NativeUInt(InstanceSize);
    if ((NativeUInt(Target) < Past) and (Owner < TargetEnd)) or
      ((NativeUInt(Data) < Past) and (Owner < SourceEnd) and
      ((NativeUInt(Data) < NativeUInt(@S.Held[0])) or (SourceEnd > NativeUInt(@S.Held[0]) + SizeOf(S.Held)))) then
      Exit;
  end;
  WriteContiguous(Data, Target, Kind, Mask, N, WordsPerVector);
  Inc(S.UnpackAddr, N);
  Inc(S.UnpackCount, N);
  S.CycleWritten := (S.CycleWritten + N) mod WL;
  Result := N * WordsPerVector;
  Inc(Self.Words, Result);
end;

// A DMA cut can split an unmasked V4-32 vector at any word. Commit
// only complete vectors and retain the exact last four decoder words.
function TPS2VIF.UnpackRawWords(Data: PCardinal; Count: Integer): Integer;
begin
  Result := 0;
  if (FIndex <> 1) or (S.MODE <> 0) or (FDataMask <> $3FFF) or (FData = nil) or
    (Count < 2) or (Count > 1024) or (S.NUM > 256) or (S.UnpackCount < 0) or (S.UnpackCount > 256) or
    (S.UnpackBits <> 0) or not (S.UnpackBitCount in [0, 32, 64, 96]) or (Words > High(Int64) - Count) then
    Exit;
  var CL := Integer(S.CYCLE and $FF);
  if (CL = 0) or (CL <> CycleWL(S.CYCLE)) or (S.CycleWritten < 0) or (S.CycleWritten >= CL) then
    Exit;
  var Pending := S.UnpackBitCount shr 5;
  var Total := Pending + Count;
  var Vectors := Total div 4;
  if (Total > (Integer(S.NUM) - S.UnpackCount) * 4) or (S.UnpackAddr < 0) or (S.UnpackAddr > $7FF) then
    Exit;
  var Offset := S.UnpackAddr and $3FF;
  if Offset + Vectors > $400 then
    Exit;
  var Src := NativeUInt(Data);
  var Dst := NativeUInt(FData);
  var Bytes := NativeUInt(Count * 4);
  if (Src > High(NativeUInt) - Bytes) or (Dst > High(NativeUInt) - $4000) then
    Exit;
  var OwnerEnd := NativeUInt(Self) + NativeUInt(InstanceSize);
  if ((Dst < OwnerEnd) and (NativeUInt(Self) < Dst + $4000)) or
    ((Src < Dst + $4000) and (Dst < Src + Bytes)) then
    Exit;
  // The held suffix is immutable until Release compacts it. Other
  // aliases of the decoder can see intermediate counter writes.
  if (Src < OwnerEnd) and (NativeUInt(Self) < Src + Bytes) then
    if (Src < NativeUInt(@S.Held[0])) or (Src + Bytes > NativeUInt(@S.Held[0]) + SizeOf(S.Held)) then
      Exit;
  var Target := PPS2Reg128(FData + Offset * 16);
  var At := 0;
  if Pending <> 0 then
  begin
    At := Min(4 - Pending, Count);
    Move(Data^, S.UnpackWords[Pending], At * 4);
    if Vectors > 0 then
    begin
      Move(S.UnpackWords[0], Target^, 16);
      Inc(Target);
    end;
  end;
  var Whole := (Count - At) div 4;
  if Whole > 0 then
  begin
    Move(Data[At], Target^, Whole * 16);
    Inc(At, Whole * 4);
    Move(Data[At - 4], S.UnpackWords[0], 16);
  end;
  if At < Count then
    Move(Data[At], S.UnpackWords[0], (Count - At) * 4);
  S.UnpackBitCount := (Total and 3) * 32;
  Inc(S.UnpackAddr, Vectors);
  Inc(S.UnpackCount, Vectors);
  S.CycleWritten := (S.CycleWritten + Vectors) mod CL;
  Inc(Words, Count);
  Result := Count;
end;

// UnpackWord for many words at once where each vector takes whole words
// (32-bit elements, V2-16, V4-16, V4-8), no fill rows are due and no bits
// wait from an earlier word (WriteVector masks and offsets them): whole
// vectors of Data (at most Count words) as UnpackWord would write them, the
// state as it would leave it. The words taken (0: none, UnpackWord goes on).
function TPS2VIF.UnpackRun(Data: PCardinal; Count: Integer): Integer;
begin
  Result := 0;
  var Cmd := S.Command;
  if (Cmd = $6C) and ((S.UnpackBitCount <> 0) or (Count and 3 <> 0)) and PS2VIFRuns then
  begin
    Result := UnpackRawWords(Data, Count);
    if Result > 0 then
      Exit;
  end;
  if (S.UnpackBitCount <> 0) or (S.UnpackBits <> 0) or not PS2VIFRuns then
    Exit;
  var VN := Integer((Cmd shr 2) and 3);
  var VL := Integer(Cmd and 3);
  var Words: Integer;
  case VL of
    0:
      Words := VN + 1;
    1:
      if VN = 1 then
        Words := 1
      else if VN = 3 then
        Words := 2
      else
        Exit(UnpackGroups(Data, Count));
    2:
      if VN = 3 then
        Words := 1
      else
        Exit(UnpackGroups(Data, Count));
  else
    Exit;
  end;
  var Unsigned := (S.CODE and $4000) <> 0;
  var CL := Integer(S.CYCLE and $FF);
  var WL := CycleWL(S.CYCLE);
  var V: TPS2Reg128;
  if (S.MODE = 0) and (CL = WL) then
  begin
    Result := UnpackContiguous(Data, Count, Words);
    if Result > 0 then
      Exit;
  end;
  // No mask, no row kept from the data and no fill rows: see UnpackPlain.
  if ((Cmd and $10) = 0) and (S.MODE <= 1) and not ((WL > CL) and (CL > 0)) then
    Exit(UnpackPlain(Data, Count, VN, VL, Words, Unsigned, CL, WL));
  while (Result + Words <= Count)
      and (S.UnpackCount < Integer(S.NUM))
      and not ((WL > CL) and (CL > 0) and (S.CycleWritten >= CL)) do
  begin
    var D := Data + Result;
    case VL of
      0:
        case VN of
          0:
            begin
              V.UW[0] := D[0];
              V.UW[1] := D[0];
              V.UW[2] := D[0];
              V.UW[3] := D[0];
            end;
          1:
            begin
              V.UW[0] := D[0];
              V.UW[1] := D[1];
              V.UW[2] := D[0];
              V.UW[3] := D[1];
            end;
          2:
            begin
              V.UW[0] := D[0];
              V.UW[1] := D[1];
              V.UW[2] := D[2];
              V.UW[3] := 0;
            end;
        else
          begin
            V.UW[0] := D[0];
            V.UW[1] := D[1];
            V.UW[2] := D[2];
            V.UW[3] := D[3];
          end;
        end;
      1:
        begin
        // Halfwords, sign-extended unless unsigned; V2-16 repeats its two.
          for var K := 0 to Words * 2 - 1 do
          begin
            var Raw := (D[K shr 1] shr ((K and 1) * 16)) and $FFFF;
            if not Unsigned and ((Raw and $8000) <> 0) then
              Raw := Raw or $FFFF0000;
            V.UW[K] := Raw;
          end;
          if VN = 1 then
          begin
            V.UW[2] := V.UW[0];
            V.UW[3] := V.UW[1];
          end;
        end;
    else
      for var K := 0 to 3 do
      begin
        var Raw := (D[0] shr (K * 8)) and $FF;
        if not Unsigned and ((Raw and $80) <> 0) then
          Raw := Raw or $FFFFFF00;
        V.UW[K] := Raw;
      end;
    end;
    // (32-bit elements stay in UnpackWords, as UnpackWord leaves them.)
    if VL = 0 then
      for var K := 0 to VN do
        S.UnpackWords[K] := D[K];
    WriteVector(V);
    Inc(Result, Words);
  end;
  Inc(Self.Words, Result);
end;

// UnpackRun's vectors (PerVector words each) with no mask, MODE 0 or 1 (the
// row added) and no fill rows: each as WriteVector writes it, its counters
// kept here meanwhile (no callback runs). (Each vector's words are read
// before it is written, as in UnpackRun: a source inside VU memory reads
// what earlier vectors wrote.)
function TPS2VIF.UnpackPlain(Data: PCardinal; Count, VN, VL, PerVector: Integer; Unsigned: Boolean; CL, WL: Integer): Integer;
var
  V, Last: array[0..3] of Cardinal;
begin
  Result := 0;
  var N := Min(Count div PerVector, Integer(S.NUM) - S.UnpackCount);
  if N <= 0 then
    Exit;
  var Addr := S.UnpackAddr;
  var Written := S.CycleWritten;
  var Skip := 1;
  if CL > WL then
    Skip := CL - WL + 1;
  var AddRow := S.MODE = 1;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  if (FIndex = 1)
    and ((CL = WL) or ((WL = 1) and (CL >= 2) and (CL <= 8)))
    and (N >= 8)
    and (N <= 256)
    and (FDataMask = $3FFF)
    and (Written >= 0)
    and (Written < WL)
    and (Addr >= 0)
    and (Addr < $100000)
    and PS2VectorAVX2 then
  begin
    var Kernel: TExpandStride := nil;
    case VN * 4 + VL of
      $05:
        if Unsigned then
          Kernel := ExpandPairUStride
        else
          Kernel := ExpandPairSStride;
      $08:
        Kernel := ExpandTripleStride;
      $0D:
        if Unsigned then
          Kernel := ExpandShortUStride
        else
          Kernel := ExpandShortSStride;
      $0E:
        if Unsigned then
          Kernel := ExpandByteUStride
        else
          Kernel := ExpandByteSStride;
    end;
    var Src := NativeUInt(Data);
    var Dest := NativeUInt(FData);
    var Obj := NativeUInt(Self);
    if Assigned(Kernel)
      and ((Src + NativeUInt(N * PerVector) * 4 <= Dest) or (Src >= Dest + $4000))
      and ((Obj + NativeUInt(InstanceSize) <= Dest) or (Obj >= Dest + $4000)) then
    begin
      var Stride := 1;
      if CL <> WL then
        Stride := CL;
      var Row: PCardinal := @ZeroRow[0];
      if AddRow then
        Row := @S.Row[0];
      var D := Data;
      var Remaining := N;
      while Remaining > 0 do
      begin
        var Offset := Addr and $3FF;
        var Span := Remaining;
        if Offset + (Span - 1) * Stride > $3FF then
          Span := 1 + ($3FF - Offset) div Stride;
        if (VL = 2) and Unsigned and (Stride = 1) then
          ExpandBytesRow(D, FData + Offset * 16, Row, Span)
        else
          Kernel(D, FData + Offset * 16, Row, Span, Stride * 16);
        Inc(Addr, Span * Stride);
        Inc(D, Span * PerVector);
        Dec(Remaining, Span);
      end;
      if VL = 0 then
      begin
        Dec(D, PerVector);
        for var K := 0 to VN do
          S.UnpackWords[K] := D[K];
      end;
      S.UnpackAddr := Addr;
      S.CycleWritten := (Written + N) mod WL;
      Inc(S.UnpackCount, N);
      Result := N * PerVector;
      Inc(Self.Words, Result);

      Exit;
    end;
  end;
{$ENDIF}
  var D := Data;
  for var I := 0 to N - 1 do
  begin
    case VL of
      0:
        begin
          for var K := 0 to VN do
            Last[K] := D[K];
          case VN of
            0:
              begin
                V[0] := Last[0];
                V[1] := Last[0];
                V[2] := Last[0];
                V[3] := Last[0];
              end;
            1:
              begin
                V[0] := Last[0];
                V[1] := Last[1];
                V[2] := Last[0];
                V[3] := Last[1];
              end;
            2:
              begin
                V[0] := Last[0];
                V[1] := Last[1];
                V[2] := Last[2];
                V[3] := 0;
              end;
          else
            begin
              V[0] := Last[0];
              V[1] := Last[1];
              V[2] := Last[2];
              V[3] := Last[3];
            end;
          end;
        end;
      1:
        begin
        // Halfwords, sign-extended unless unsigned; V2-16 repeats its two.
          for var K := 0 to PerVector * 2 - 1 do
          begin
            var Raw := (D[K shr 1] shr ((K and 1) * 16)) and $FFFF;
            if not Unsigned and ((Raw and $8000) <> 0) then
              Raw := Raw or $FFFF0000;
            V[K] := Raw;
          end;
          if VN = 1 then
          begin
            V[2] := V[0];
            V[3] := V[1];
          end;
        end;
    else
      begin
        var W := D[0];
        for var K := 0 to 3 do
        begin
          var Raw := (W shr (K * 8)) and $FF;
          if not Unsigned and ((Raw and $80) <> 0) then
            Raw := Raw or $FFFFFF00;
          V[K] := Raw;
        end;
      end;
    end;
    if AddRow then
      for var K := 0 to 3 do
        V[K] := Cardinal(UInt64(V[K]) + S.Row[K]);
    var P := PCardinal(FData + ((Cardinal(Addr) * 16) and FDataMask));
    P[0] := V[0];
    P[1] := V[1];
    P[2] := V[2];
    P[3] := V[3];
    // Write cycle: after WL writes, skip CL - WL vectors.
    Inc(Written);
    if Written >= WL then
    begin
      Written := 0;
      Inc(Addr, Skip);
    end
    else
      Inc(Addr);
    Inc(D, PerVector);
  end;
  // (32-bit elements stay in UnpackWords, as UnpackWord leaves them.)
  if VL = 0 then
    for var K := 0 to VN do
      S.UnpackWords[K] := Last[K];
  S.UnpackAddr := Addr;
  S.CycleWritten := Written;
  Inc(S.UnpackCount, N);
  Result := N * PerVector;
  Inc(Self.Words, Result);
end;

// UnpackRun for the formats whose vectors share words (S-16, V3-16, S-8, V2-8,
// V3-8, V4-5): whole groups of words that end with a vector (the bits as
// UnpackWord gathers them, none left over), every vector of a group within
// NUM, outside fill mode.
function TPS2VIF.UnpackGroups(Data: PCardinal; Count: Integer): Integer;
begin
  Result := 0;
  var Cmd := S.Command;
  var VN := Integer((Cmd shr 2) and 3);
  var VL := Integer(Cmd and 3);
  // Words and vectors per group, and the vector's bits.
  var Group, Vectors, VecBits: Integer;
  case VL of
    1:
      case VN of
        0:
          begin
            Group := 1;
            Vectors := 2;
            VecBits := 16;
          end;
        2:
          begin
            Group := 3;
            Vectors := 2;
            VecBits := 48;
          end;
      else
        Exit;
      end;
    2:
      case VN of
        0:
          begin
            Group := 1;
            Vectors := 4;
            VecBits := 8;
          end;
        1:
          begin
            Group := 1;
            Vectors := 2;
            VecBits := 16;
          end;
        2:
          begin
            Group := 3;
            Vectors := 4;
            VecBits := 24;
          end;
      else
        Exit;
      end;
    3:
      begin
        Group := 1;
        Vectors := 2;
        VecBits := 16;
      end;
  else
    Exit;
  end;
  var CL := Integer(S.CYCLE and $FF);
  var WL := CycleWL(S.CYCLE);
  if (WL > CL) and (CL > 0) then
    Exit;
  var Unsigned := (S.CODE and $4000) <> 0;
{$IF DEFINED(CPUX64) AND DEFINED(MSWINDOWS)}
  if (Cmd = $69) and (FIndex = 1) and (FDataMask = $3FFF) and (S.MODE <= 1)
    and ((CL = WL) or ((WL = 1) and (CL > 1))) and (S.CycleWritten >= 0) and (S.CycleWritten < WL)
    and (S.UnpackAddr >= 0) and (S.UnpackAddr < $100000) and (S.UnpackCount >= 0)
    and (S.NUM <= 256) and (Count >= 6) and PS2VectorAVX2 then
  begin
    var Pairs := Min(Count div 3, (Integer(S.NUM) - S.UnpackCount) div 2);
    var Stride := 1;
    if CL <> WL then
      Stride := CL;
    var Offset := S.UnpackAddr and $3FF;
    if (Pairs >= 2) and (Offset + (2 * Pairs - 1) * Stride < $400) then
    begin
      var Input := NativeUInt(Data);
      var Target := NativeUInt(FData);
      var Owner := NativeUInt(Self);
      var Bytes := NativeUInt(Pairs * 12);
      // Held words are immutable here. Aliased input still needs to
      // observe the preceding vector store and decoder state changes.
      if (Input <= High(NativeUInt) - Bytes) and (Target <= High(NativeUInt) - $4000)
        and ((Input + Bytes <= Target) or (Input >= Target + $4000))
        and ((Target + $4000 <= Owner) or (Target >= Owner + NativeUInt(InstanceSize)))
        and ((Input + Bytes <= Owner) or (Input >= Owner + NativeUInt(InstanceSize))
          or ((Input >= NativeUInt(@S.Held[0])) and (Input + Bytes <= NativeUInt(@S.Held[0]) + SizeOf(S.Held)))) then
      begin
        var Row: PCardinal := @ZeroRow[0];
        if S.MODE = 1 then
          Row := @S.Row[0];
        ExpandTriple16(Data, FData + Offset * 16, Row, @TripleMask[Unsigned, 0], Pairs, Stride * 16);
        Inc(S.UnpackAddr, 2 * Pairs * Stride);
        Inc(S.UnpackCount, 2 * Pairs);
        S.CycleWritten := (S.CycleWritten + 2 * Pairs) mod WL;
        Result := 3 * Pairs;
        Inc(Self.Words, Result);
        Exit;
      end;
    end;
  end;
{$ENDIF}
  var ElemBits := 32 shr VL;
  var Mask := (Cardinal(1) shl ElemBits) - 1;
  var Sign := Cardinal(1) shl (ElemBits - 1);
  var V: TPS2Reg128;
  while (Result + Group <= Count) and (S.UnpackCount + Vectors <= Integer(S.NUM)) do
  begin
    var D := Data + Result;
    for var N := 0 to Vectors - 1 do
    begin
      var At := N * VecBits;
      if VL = 3 then
      begin
        var X := (D[At shr 5] shr (At and 31)) and $FFFF;
        V.UW[0] := (X and $1F) shl 3;
        V.UW[1] := ((X shr 5) and $1F) shl 3;
        V.UW[2] := ((X shr 10) and $1F) shl 3;
        V.UW[3] := ((X shr 15) and 1) shl 7;
      end
      else
      begin
        var E: array[0..2] of Cardinal;
        for var K := 0 to VN do
        begin
          var B := At + K * ElemBits;
          var Raw := (D[B shr 5] shr (B and 31)) and Mask;
          if not Unsigned and ((Raw and Sign) <> 0) then
            Raw := Raw or not Mask;
          E[K] := Raw;
        end;
        case VN of
          0:
            begin
              V.UW[0] := E[0];
              V.UW[1] := E[0];
              V.UW[2] := E[0];
              V.UW[3] := E[0];
            end;
          1:
            begin
              V.UW[0] := E[0];
              V.UW[1] := E[1];
              V.UW[2] := E[0];
              V.UW[3] := E[1];
            end;
        else
          begin
            V.UW[0] := E[0];
            V.UW[1] := E[1];
            V.UW[2] := E[2];
            V.UW[3] := 0;
          end;
        end;
      end;
      WriteVector(V);
    end;
    Inc(Result, Group);
  end;
  Inc(Self.Words, Result);
end;

procedure TPS2VIF.UnpackWord(W: Cardinal);
begin
  var Cmd := S.Command;
  var VN := Integer((Cmd shr 2) and 3);
  var VL := Integer(Cmd and 3);
  var Unsigned := (S.CODE and $4000) <> 0;
  var ElemBits := 32 shr VL;
  var VecBits: Integer;
  if VL = 3 then
    VecBits := 16
  else
    VecBits := ElemBits * (VN + 1);
  if VL = 0 then
    S.UnpackWords[(S.UnpackBitCount shr 5) and 3] := W
  else
    S.UnpackBits := S.UnpackBits or (UInt64(W) shl S.UnpackBitCount);
  Inc(S.UnpackBitCount, 32);
  var CL := Integer(S.CYCLE and $FF);
  var WL := CycleWL(S.CYCLE);
  while (S.UnpackBitCount >= VecBits) and (S.UnpackCount < Integer(S.NUM)) do
  begin
    // Fill mode writes the rows beyond CL from the mask/row without data.
    if (WL > CL) and (CL > 0) and (S.CycleWritten >= CL) then
    begin
      var Fill: TPS2Reg128;
      for var K := 0 to 3 do
        Fill.UW[K] := S.Row[K];
      WriteVector(Fill);
      Continue;
    end;
    var V: TPS2Reg128;
    if VL = 3 then
    begin
      var X := Cardinal(S.UnpackBits and $FFFF);
      V.UW[0] := (X and $1F) shl 3;
      V.UW[1] := ((X shr 5) and $1F) shl 3;
      V.UW[2] := ((X shr 10) and $1F) shl 3;
      V.UW[3] := ((X shr 15) and 1) shl 7;
    end
    else
    begin
      var E: array[0..3] of Cardinal;
      for var K := 0 to VN do
      begin
        var Raw: Cardinal;
        if VL = 0 then
          Raw := S.UnpackWords[K]
        else
          Raw := Cardinal((S.UnpackBits shr (K * ElemBits)) and ((UInt64(1) shl ElemBits) - 1));
        if (ElemBits < 32) and not Unsigned and ((Raw and (Cardinal(1) shl (ElemBits - 1))) <> 0) then
          Raw := Raw or not ((Cardinal(1) shl ElemBits) - 1);
        E[K] := Raw;
      end;
      case VN of
        0:
          for var K := 0 to 3 do
            V.UW[K] := E[0];
        1:
          begin
            V.UW[0] := E[0];
            V.UW[1] := E[1];
            V.UW[2] := E[0];
            V.UW[3] := E[1];
          end;
        2:
          begin
            V.UW[0] := E[0];
            V.UW[1] := E[1];
            V.UW[2] := E[2];
            V.UW[3] := 0;
          end;
      else
        for var K := 0 to 3 do
          V.UW[K] := E[K];
      end;
    end;
    // A 64-bit vector (V4-16) takes all the bits: shifts by 64 do nothing.
    if VecBits >= 64 then
      S.UnpackBits := 0
    else if VL <> 0 then
      S.UnpackBits := S.UnpackBits shr VecBits;
    Dec(S.UnpackBitCount, VecBits);
    WriteVector(V);
  end;
  // Fill rows that end the command.
  while (WL > CL) and (CL > 0) and (S.CycleWritten >= CL) and (S.UnpackCount < Integer(S.NUM)) and
      (S.Remaining <= 1) do
  begin
    var Fill: TPS2Reg128;
    for var K := 0 to 3 do
      Fill.UW[K] := S.Row[K];
    WriteVector(Fill);
  end;
end;

function TPS2VIF.TakeDirectSent: Boolean;
begin
  Result := FDirectSent;
  FDirectSent := False;
end;

// The current boundary has already passed Waits. Independent complete
// unmasked commands can finish in one run, including their original IRQ.
function TPS2VIF.CompleteUnpackCommand(Data: PCardinal; Count: Integer; Source: TPS2VIFInput): Integer;
begin
  Result := 0;
  if not PS2VIFRuns or (FIndex <> 1) or (FData = nil) or (FDataMask <> $3FFF) or
    (Count < 2) or (S.Remaining <> 0) or ((S.HeldCount <> 0) and (Source = viDirect)) or CaptureUnfinished or (S.MODE <> 0) then
    Exit;
  var W := Data^;
  var Cmd := (W shr 24) and $7F;
  var PerVector: Integer;
  case Cmd of
    $60, $65, $6E:
      PerVector := 1;
    $64, $6D:
      PerVector := 2;
    $68:
      PerVector := 3;
    $6C:
      PerVector := 4;
  else
    Exit;
  end;
  var CL := Integer(S.CYCLE and $FF);
  if (CL = 0) or (CL <> CycleWL(S.CYCLE)) or ((FGIF <> nil) and (FGIF.TagLog <> nil)) then
    Exit;
  var Num := Integer((W shr 16) and $FF);
  if Num = 0 then
    Num := 256;
  var Need := Num * PerVector;
  if (Need >= Count) or (Words > High(Int64) - Need - 1) or
    ((W and $8000 <> 0) and (S.TOPS > $3FF)) then
    Exit;
  var Input := NativeUInt(Data);
  var Target := NativeUInt(FData);
  var Owner := NativeUInt(Self);
  var OwnerEnd := Owner + NativeUInt(InstanceSize);
  if (NativeUInt(Count) > High(NativeUInt) div 4) or (Target > High(NativeUInt) - $4000) then
    Exit;
  var Bytes := NativeUInt(Count) * 4;
  if Input > High(NativeUInt) - Bytes then
    Exit;
  var InputEnd := Input + Bytes;
  if ((Input < Target + $4000) and (Target < InputEnd)) or
    ((Target < OwnerEnd) and (Owner < Target + $4000)) then
    Exit;
  if Source <> viDirect then
  begin
    // Release owns this immutable FIFO suffix until the original compaction.
    if (S.HeldCount > Length(S.Held)) or (Input < NativeUInt(@S.Held[0])) or
      (InputEnd > NativeUInt(@S.Held[0]) + NativeUInt(S.HeldCount) * 4) then
      Exit;
  end
  else if (Input < OwnerEnd) and (Owner < InputEnd) then
    Exit;
  // The header already supplies the exact count and format. No fill,
  // skip or interrupt can occur before the entire payload is written.
  if (Cmd in [$68, $6C, $6E]) or ((Cmd = $60) and (Num = 1)) then
  begin
    var Addr := Integer(W and $3FF);
    if (W and $8000) <> 0 then
      Inc(Addr, Integer(S.TOPS));
    var Offset := Addr and $3FF;
    if Offset + Num <= $400 then
    begin
      // Release owns the entire checked suffix. Continue only across
      // local boundaries without IRQ, checkpoint, stall or cycle change.
      while True do
      begin
        S.CODE := W;
        WriteContiguous(Data + Result + 1, PPS2Reg128(FData + Offset * 16), Cmd and $F, 0, Num, PerVector);
        S.NUM := Cardinal(Num);
        S.UnpackAddr := Addr + Num;
        S.UnpackCount := Num;
        S.CycleIndex := 0;
        S.CycleWritten := Num mod CL;
        S.UnpackBits := 0;
        S.UnpackBitCount := 0;
        Inc(Result, Need + 1);
        Inc(Words, Need + 1);
        FinishCommand;
        if (Source <> viHeldRun) or ((W and $80000000) <> 0) or (Result >= Count) then
          Exit;
        if (S.TOPS > $3FF) or (Words > High(Int64) - (Count - Result)) or ((FGIF <> nil) and (FGIF.TagLog <> nil)) then
          Exit;
        while (Result < Count) and (Data[Result] shr 24 = 0) do
        begin
          S.CODE := Data[Result];
          Inc(Result);
          Inc(Words);
        end;
        if Result >= Count then
          Exit;
        W := Data[Result];
        Cmd := W shr 24;
        case Cmd of
          $68:
            PerVector := 3;
          $6C:
            PerVector := 4;
          $60, $6E:
            PerVector := 1;
        else
          Exit;
        end;
        Num := Integer((W shr 16) and $FF);
        Need := Num * PerVector;
        if (Num = 0) or ((Cmd = $60) and (Num <> 1)) or (Need >= Count - Result) then
          Exit;
        Addr := Integer(W and $3FF);
        if (W and $8000) <> 0 then
          Inc(Addr, Integer(S.TOPS));
        Offset := Addr and $3FF;
        if Offset + Num > $400 then
          Exit;
      end;
    end;
  end;
  // The existing complete-vector decoder can consume the final whole
  // vector too: no fill rows, partial words or observable intermediate state.
  Inc(Words);
  StartCommand(W);
  var Taken := UnpackRun(Data + 1, Need);
  Dec(S.Remaining, Taken);
  if S.Remaining = 0 then
    FinishCommand;
  Result := Taken + 1;
end;

function TPS2VIF.Feed(Data: PCardinal; Count: Integer): Integer;
begin
  Result := FeedWords(Data, Count, Count);
end;

// Count ends at the current quad. DMA may supply further complete quads
// for a whole independent UNPACK or for the FIFO once a wait starts.
function TPS2VIF.FeedWords(Data: PCardinal; Count, Available: Integer): Integer;
begin
  FDomain.Check;
  Result := 0;
  while Result < Count do
  begin
    // Inside an UNPACK nothing stalls the VIF until the command ends: its
    // data words go straight to the unpacker.
    if (S.Remaining > 0)
      and (S.Command >= $60)
      and (S.HeldCount = 0)
      and not CaptureUnfinished
      and not Stalled
      and not S.WaitVU then
    begin
      while (Result < Count) and (S.Remaining > 0) do
      begin
        // Include the last complete vector too. Fill cycles can still need
        // the trailing masked rows from UnpackWord at the command boundary.
        var Limit := Integer(S.Remaining);
        var CL := Integer(S.CYCLE and $FF);
        if (CL <> 0) and (CycleWL(S.CYCLE) > CL) then
          Dec(Limit);
        var Run := UnpackRun(Data + Result, Min(Count - Result, Limit));
        if Run > 0 then
        begin
          Inc(Result, Run);
          Dec(S.Remaining, Run);
        end
        else
        begin
          Inc(Words);
          UnpackWord(Data[Result]);
          Dec(S.Remaining);
          Inc(Result);
        end;
      end;
      if S.Remaining = 0 then
        FinishCommand;
      Continue;
    end;
    // Inside DIRECT/DIRECTHL the same: whole quadwords go to the GIF as
    // ProcessWord would hand them over (through FDirectBuf), the last word
    // of the command left to it.
    if ((S.Command = $50) or (S.Command = $51))
      and (S.Remaining > 1)
      and (S.HeldCount = 0)
      and not CaptureUnfinished
      and not Stalled
      and not S.WaitVU
      and PS2VIFRuns then
    begin
      if (FDirectWords = 0) and (FGIF <> nil) then
      begin
        var Quads := Min((Count - Result) div 4, (S.Remaining - 1) div 4);
        if (Quads >= 2) and (NativeUInt(Quads) <= High(NativeUInt) div SizeOf(TPS2Reg128)) then
        begin
          var Source := NativeUInt(Data + Result);
          var Bytes := NativeUInt(Quads) * SizeOf(TPS2Reg128);
          if (Source <= High(NativeUInt) - Bytes)
            and ((Source + Bytes <= NativeUInt(Self)) or (Source >= NativeUInt(Self) + NativeUInt(InstanceSize))) then
          begin
            var Taken := FGIF.TransferDirectRun(Data + Result, Quads);
            if Taken > 0 then
            begin
              // Keep even the private staging value as repeated calls leave it.
              Move((Data + Result + (Taken - 1) * 4)^, FDirectBuf, SizeOf(FDirectBuf));
              FDirectSent := True;
              Inc(Words, Taken * 4);
              Inc(Result, Taken * 4);
              Dec(S.Remaining, Taken * 4);
            end;
          end;
        end;
      end;
      while (Result < Count) and (S.Remaining > 1) do
      begin
        if (FDirectWords = 0) and (FGIF <> nil) and (Count - Result >= 4) and (S.Remaining > 4) then
        begin
          var D := Data + Result;
          FDirectBuf.UW[0] := D[0];
          FDirectBuf.UW[1] := D[1];
          FDirectBuf.UW[2] := D[2];
          FDirectBuf.UW[3] := D[3];
          FGIF.TransferDirect(FDirectBuf);
          FDirectSent := True;
          Inc(Words, 4);
          Inc(Result, 4);
          Dec(S.Remaining, 4);
          Continue;
        end;
        ProcessWord(Data[Result]);
        Inc(Result);
      end;
      Continue;
    end;
    var W := Data[Result];
    if (S.HeldCount > 0) or Waits(W) then
    begin
      // From this word on there can be no command boundary until Release.
      // Check the logical limit before each additional quad, not each word.
      var Held := S.HeldCount;
      if (FIndex = 1) and PS2VIFRuns and (Held >= 0) and (Held < Length(S.Held)) then
      begin
        var Take := Min(Count - Result, Length(S.Held) - Held);
        if (Available > Count) and (Held + Take < 64) and ((FDomain = nil) or (FDomain.Depth > 0)) then
          Inc(Take, Min(Available - Count, ((64 - Held - Take + 3) div 4) * 4));
        var Source := Data + Result;
        var First := NativeUInt(Source);
        var Bytes := NativeUInt(Take * SizeOf(Cardinal));
        // Aliased input may see earlier FIFO writes or the wait itself.
        if (First <= High(NativeUInt) - Bytes) and ((First + Bytes <= NativeUInt(Self))
          or (First >= NativeUInt(Self) + NativeUInt(InstanceSize))) then
        begin
          if Held = 0 then
          begin
            // Waits may have scheduled an event after reading this word.
            S.Held[0] := W;
            if Take > 1 then
              Move(Source[1], S.Held[1], Bytes - SizeOf(Cardinal));
          end
          else
            Move(Source^, S.Held[Held], Bytes);
          Inc(S.HeldCount, Take);
          Inc(Result, Take);
          Exit;
        end;
      end;
      if not Hold(W) then
        Exit;
    end
    else
    begin
      if (W shr 24 = 0) and (S.Remaining = 0) and (FIndex = 1) and PS2VIFRuns and not CaptureUnfinished then
      begin
        Result := ConsumePadding(Data, Result, Count, W);
        Continue;
      end;
      if (S.Remaining = 0) and ((W shr 24) and $70 = $60) then
      begin
        // An UNPACK can start partway through a DMA quad. The same
        // ownership and alias checks as FeedQuads apply after callbacks.
        var Limit := Count;
        if (Available > Count) and ((W and $F0000000) = $60000000) and
          ((FDomain = nil) or ((FDomain.Depth > 0) and ((NativeUInt(FData) + $4000 <= NativeUInt(FDomain))
          or (NativeUInt(FDomain) + NativeUInt(FDomain.InstanceSize) <= NativeUInt(FData))))) then
          Limit := Available;
        var Taken := CompleteUnpackCommand(Data + Result, Limit - Result);
        if Taken > 0 then
        begin
          Inc(Result, Taken);
          // Decode the rest of the last accepted quad at its normal
          // command boundaries, including any interrupt or stall.
          if Result > Count then
            Count := (Result + 3) and not 3;
          Continue;
        end;
      end;
      ProcessWord(W);
    end;
    Inc(Result);
  end;
end;

// Interior of a VIF1 MPG command: no boundary, stall or callback occurs
// while these quadwords are consumed. Leave its last word to ProcessWord.
function TPS2VIF.UploadMicroQuads(Data: PCardinal; Available: Integer): Integer;
begin
  Result := 0;
  if not PS2VIFRuns
    or (FIndex <> 1)
    or (FCodeMask <> $3FFF)
    or (FVU = nil)
    or (FCode <> FVU.Code)
    or (Data = nil)
    or (S.Remaining <= 8)
    or (S.Remaining > 512)
    or (S.HeldCount <> 0)
    or CaptureUnfinished
    or Stalled
    or S.WaitVU
    or ((S.MPGAddr and 3) <> 0) then
    Exit;
  var Offset := S.MPGAddr and FCodeMask;
  var Quads := Min(Min(Available, (S.Remaining - 1) div 4), Integer((FCodeMask + 1 - Offset) div 16));
  if Quads < 2 then
    Exit;
  var Taken := Quads * 4;
  var Bytes := Cardinal(Taken * SizeOf(Cardinal));
  if (S.MPGAddr > High(Cardinal) - Bytes)
    or (Words > High(Int64) - Taken)
    or (NativeUInt(Data) > High(NativeUInt) - Bytes)
    or (NativeUInt(FCode) > High(NativeUInt) - FCodeMask - 1) then
    Exit;
  // The scalar path updates VIF fields after each word, which aliased
  // input can see. A destination must not modify the parser itself.
  var Owner := NativeUInt(Self);
  var OwnerEnd := Owner + NativeUInt(InstanceSize);
  if ((NativeUInt(Data) < OwnerEnd) and (Owner < NativeUInt(Data) + Bytes))
    or ((NativeUInt(FCode) < OwnerEnd) and (Owner < NativeUInt(FCode) + FCodeMask + 1)) then
    Exit;
  if (FDomain <> nil)
    and (NativeUInt(FCode) < NativeUInt(FDomain) + NativeUInt(FDomain.InstanceSize))
    and (NativeUInt(FDomain) < NativeUInt(FCode) + FCodeMask + 1) then
    Exit;
  if not FVU.TryUploadMicroWords(Offset, Data, Taken) then
    Exit;
  Inc(S.MPGAddr, Bytes);
  Inc(Words, Taken);
  Dec(S.Remaining, Taken);
  Result := Quads;
end;

function TPS2VIF.FeedQuads(Data: PCardinal; Count: Integer): Integer;
begin
  FDomain.Check;
  // FIFO: 8 quadwords on VIF0, 16 on VIF1.
  var FIFOWords := 32;
  if FIndex = 1 then
    FIFOWords := 64;
  // DMA owns this input until FeedQuads returns.
  var CompleteInput := (FIndex = 1) and PS2VIFRuns and (FDataMask = $3FFF)
    and (FData <> nil) and (Count <= MaxInt div 4)
    and (NativeUInt(FData) <= High(NativeUInt) - $4000);
  Result := 0;
  while Result < Count do
  begin
    if S.HeldCount >= FIFOWords then
    begin
      OfferWaitingPrefix;
      Exit;
    end;
    if (S.Command = $4A) and (Count - Result >= 2) and (Result <= MaxInt div 4 - 128) then
    begin
      var Taken := UploadMicroQuads(Data + Result * 4, Count - Result);
      if Taken <> 0 then
      begin
        Inc(Result, Taken);
        Continue;
      end;
    end;
    if CompleteInput and (Count - Result >= 2) and (S.HeldCount = 0) and (S.Remaining = 0)
      and not S.StallNext and not S.StopNext and not S.WaitVU and not Stalled then
    begin
      var W := Data[Result * 4];
      var Cmd := (W shr 24) and $7F;
      var Num := (W shr 16) and $FF;
      // No IRQ or VU wait can occur inside this independent command.
      // Only try commands that cannot complete in the original one quad.
      // CompleteUnpackCommand checks format, mode, actual bytes and aliases.
      if ((W and $F0000000) = $60000000) and ((Num = 0) or (Num >= 4)
        or ((Num >= 2) and (Cmd in [$64, $68, $6D])) or (Cmd = $6C)) then
      begin
        FDomain.Check;
        var Run := 0;
        // A preceding callback may have attached a different domain.
        // Stores must not affect the skipped interior ownership checks.
        if (FDomain = nil) or (NativeUInt(FData) + $4000 <= NativeUInt(FDomain))
          or (NativeUInt(FDomain) + NativeUInt(FDomain.InstanceSize) <= NativeUInt(FData)) then
          Run := CompleteUnpackCommand(Data + Result * 4, (Count - Result) * 4);
        if Run > 0 then
        begin
          var Quads := (Run + 3) div 4;
          // Process the remainder of this last quad normally, including a
          // following wait or interrupt. Never consume an extra quad there.
          if Run < Quads * 4 then
            Feed(Data + Result * 4 + Run, Quads * 4 - Run);
          Inc(Result, Quads);
          Continue;
        end;
      end;
    end;
    // Feed can finish an UNPACK in bulk. Keep DIRECT's last word
    // separate as it can hand a packet to the GIF.
    if (S.Remaining > 5)
      and ((S.Command >= $60) or (((S.Command = $50) or (S.Command = $51)) and PS2VIFRuns))
      and (S.HeldCount = 0)
      and not CaptureUnfinished
      and not Stalled
      and not S.WaitVU then
    begin
      var N := Min(Count - Result, (S.Remaining - Ord(S.Command < $60)) div 4);
      Feed(Data + Result * 4, N * 4);
      Inc(Result, N);
      Continue;
    end;
    if CompleteInput then
    begin
      var Accepted := FeedWords(Data + Result * 4, 4, (Count - Result) * 4);
      // Even if a callback filled the FIFO, the port has accepted the
      // quad it was decoding (and always at least the first one).
      Inc(Result, Max(1, (Accepted + 3) div 4));
    end
    else
    begin
      Feed(Data + Result * 4, 4);
      Inc(Result);
    end;
  end;
  OfferWaitingPrefix;
end;

procedure TPS2VIF.ProcessWord(W: Cardinal);
begin
  Inc(Words);
  if S.Remaining = 0 then
  begin
    // A non-interrupting NOP still replaces CODE after the boundary wait.
    if (W shr 24 = 0) and not CaptureUnfinished then
    begin
      S.CODE := W;
      S.Command := 0;
      Exit;
    end;
    StartCommand(W);
    Exit;
  end;
  if CaptureUnfinished then
  begin
    CommandRing[CommandRingPos and High(CommandRing)][0] := W;
    CommandRing[CommandRingPos and High(CommandRing)][1] := $EEEEEEEE;
    CommandRing[CommandRingPos and High(CommandRing)][2] := 0;
    Inc(CommandRingPos);
  end;
  case S.Command of
    $20:
      S.MASK := W;
    $30:
      S.Row[4 - S.Remaining] := W;
    $31:
      S.Col[4 - S.Remaining] := W;
    $4A:
      begin
        PCardinal(FCode + (S.MPGAddr and FCodeMask))^ := W;
        FVU.NoteCodeWritten;
        S.MPGAddr := S.MPGAddr + 4;
      end;
    $50, $51:
      begin
        FDirectBuf.UW[FDirectWords] := W;
        Inc(FDirectWords);
        if FDirectWords = 4 then
        begin
          FDirectWords := 0;
          if FGIF <> nil then
          begin
            FGIF.TransferDirect(FDirectBuf);
            FDirectSent := True;
          end;
        end;
      end;
    $60..$7F:
      UnpackWord(W);
  end;
  Dec(S.Remaining);
  if S.Remaining = 0 then
    FinishCommand;
end;

function TPS2VIF.Read(Address: Cardinal; Size: Integer): UInt64;
begin
  FDomain.Check;
  var R: TPS2VIFRegisters;
  GetRegisters(R);
  Result := RegisterValue(R, FIndex, Address and $1F0, FVU.Busy(Now));
end;

procedure TPS2VIF.SaveDomain(out C: TPS2VIFSaved);
begin
  C.S := S;
  C.DirectBuf := FDirectBuf;
  C.DirectWords := FDirectWords;
  C.DirectSent := FDirectSent;
  C.Words := Words;
  C.Starts := Starts;
  C.Unfinished := Unfinished;
end;

procedure TPS2VIF.RestoreDomain(const C: TPS2VIFSaved);
begin
  CancelPreparedPrefix;
  FPreparedHeldAt := -1;
  S := C.S;
  FDirectBuf := C.DirectBuf;
  FDirectWords := C.DirectWords;
  FDirectSent := C.DirectSent;
  Words := C.Words;
  Starts := C.Starts;
  Unfinished := C.Unfinished;
end;

procedure TPS2VIF.GetRegisters(out R: TPS2VIFRegisters);
begin
  R.STAT := S.STAT;
  R.ERR := S.ERR;
  R.MARK := S.MARK;
  R.CYCLE := S.CYCLE;
  R.MODE := S.MODE;
  R.NUM := S.NUM;
  R.MASK := S.MASK;
  R.CODE := S.CODE;
  R.ITOPS := S.ITOPS;
  R.BASE := S.BASE;
  R.OFST := S.OFST;
  R.TOPS := S.TOPS;
  R.ITOP := S.ITOP;
  R.TOP := S.TOP;
  Move(S.Row, R.Row, SizeOf(R.Row));
  Move(S.Col, R.Col, SizeOf(R.Col));
  R.Remaining := S.Remaining;
  R.HeldCount := S.HeldCount;
  R.DBF := S.DBF;
  R.Path3Masked := S.Path3Masked;
end;

class function TPS2VIF.RegisterValue(const R: TPS2VIFRegisters; Index: Integer; Offset: Cardinal; VUBusy: Boolean): Cardinal;
begin
  case Offset of
    $000:
      begin
      // STAT: VPS (waiting for data while a command is open, or a
      // command fetched while stalled), VEW, MRK, DBF, VSS/VFS/VIS, INT,
      // FQC (0, as hardware reads with held data in ps2autotests).
        var V := R.STAT and $FC0;
        if R.Remaining > 0 then
          V := V or 1
        else if ((R.STAT and $700) <> 0) and (R.HeldCount > 0) then
          V := V or 2;
        if VUBusy then
          V := V or 4;
        if R.DBF then
          V := V or $80;
        if R.Path3Masked then
          V := V or $10;
        Result := V;
      end;
    $020:
      Result := R.ERR;
    $030:
      Result := R.MARK;
    $040:
      Result := R.CYCLE;
    $050:
      Result := R.MODE;
    $060:
      if Index = 0 then
        Result := R.NUM and $FF
      else
        Result := R.NUM;
    $070:
      Result := R.MASK;
    $080:
      Result := R.CODE;
    $090:
      Result := R.ITOPS;
    $0A0:
      Result := R.BASE;
    $0B0:
      Result := R.OFST;
    $0C0:
      Result := R.TOPS;
    $0D0:
      Result := R.ITOP;
    $0E0:
      Result := R.TOP;
    $100:
      Result := R.Row[0];
    $110:
      Result := R.Row[1];
    $120:
      Result := R.Row[2];
    $130:
      Result := R.Row[3];
    $140:
      Result := R.Col[0];
    $150:
      Result := R.Col[1];
    $160:
      Result := R.Col[2];
    $170:
      Result := R.Col[3];
  else
    Result := 0;
  end;
end;

procedure TPS2VIF.Write(Address: Cardinal; Value: UInt64; Size: Integer);
begin
  FDomain.Check;
  case Address and $1F0 of
    $010:
      begin
      // FBRST: reset with the FIFO (bit 0), force break (1: VFS now),
      // STOP (2: VSS at the next command), stall cancel (3: clears VSS,
      // VFS, VIS, INT, ER0, ER1; held words run).
        var Resume := False;
        if (Value and 1) <> 0 then
        begin
          Reset;
          Resume := True;
        end;
        if (Value and 2) <> 0 then
          S.STAT := S.STAT or $200;
        if (Value and 4) <> 0 then
          S.StopNext := True;
        if (Value and 8) <> 0 then
        begin
          S.STAT := S.STAT and not Cardinal($3F00);
          S.StallNext := False;
          S.StopNext := False;
          Release;
        end
        else if Resume and Assigned(FOnResume) then
          FOnResume();
      end;
    $020:
      S.ERR := Cardinal(Value);
    $030:
      begin
      // MARK: writes clear MRK.
        S.MARK := Cardinal(Value);
        S.STAT := S.STAT and not Cardinal($40);
      end;
    $100:
      S.Row[0] := Cardinal(Value);
    $110:
      S.Row[1] := Cardinal(Value);
    $120:
      S.Row[2] := Cardinal(Value);
    $130:
      S.Row[3] := Cardinal(Value);
    $140:
      S.Col[0] := Cardinal(Value);
    $150:
      S.Col[1] := Cardinal(Value);
    $160:
      S.Col[2] := Cardinal(Value);
    $170:
      S.Col[3] := Cardinal(Value);
  end;
end;

procedure TPS2VIF.WriteFIFO(Address: Cardinal; const Value: TPS2Reg128);
begin
  var V := Value;
  Feed(@V.UW[0], 4);
end;

procedure TPS2VIF.SerializeState(State: TStateArchive);
begin
  State.Field(S, SizeOf(S));
  State.Field(FDirectBuf, SizeOf(FDirectBuf));
  State.Field(FDirectWords, SizeOf(FDirectWords));
end;

{ TPS2VIFPort }

constructor TPS2VIFPort.Create(VIF: TPS2VIF);
begin
  inherited Create;
  FVIF := VIF;
end;

function TPS2VIFPort.Push(Channel: Integer; Data: PByte; Count: Integer): Integer;
begin
  Result := FVIF.FeedQuads(PCardinal(Data), Count);
end;

function TPS2VIFPort.Pull(Channel: Integer; Data: PByte; Count: Integer): Integer;
begin
  Result := 0;
  if FVIF.FIndex <> 1 then
    Exit;
  // Reverse VIF1 DMA returns the GS local-to-host stream.
  var Value: TPS2Reg128;
  while Result < Count do
  begin
    if not FVIF.FGIF.GS.ReadImage(Value) then
      Break;
    PPS2Reg128(Data)[Result] := Value;
    Inc(Result);
  end;
end;

// (As FeedQuads takes a quadword: while the FIFO is not full.)
function TPS2VIFPort.TagRoom(Channel: Integer): Boolean;
begin
  var FIFOWords := 32;
  if FVIF.FIndex = 1 then
    FIFOWords := 64;
  Result := FVIF.S.HeldCount < FIFOWords;
end;

procedure TPS2VIFPort.Tag(Channel: Integer; const Tag: TPS2Reg128);
begin
  // TTE: the upper half of the DMA tag goes to the VIF as two words.
  var T := Tag;
  FVIF.Feed(@T.UW[2], 2);
end;

// DIRECT data reaches the GS after what is queued before it (PATH1 packets
// from earlier kicks, drawing in progress): the channel ends once the GS has
// drawn it all.
function TPS2VIFPort.BusyFromGS: Boolean;
begin
  Result := FVIF.TakeDirectSent;
end;

function TPS2VIFPort.TakeBusyCycles: Int64;
begin
  Result := 0;
  if FVIF.TakeDirectSent then
    Result := FVIF.FGIF.GSBusyCycles;
end;

end.

