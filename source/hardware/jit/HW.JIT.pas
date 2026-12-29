unit HW.JIT;

// Code generated at run time, for any core (the N64 CPU's blocks first). A
// core writes it in TJitAsm's few operations, over registers by role
// (TJitReg) and simple operands (TJitOp), and knows no host instruction. A
// backend turns them into one host's instructions and calling convention in
// executable memory, with unwind data so exceptions pass through the code:
// x64 instructions (TJitAsmX64) with the Win64 convention (TJitAsmWin64) or
// Linux's System V one (TJitAsmSysV64), AArch64 instructions with AAPCS64
// (TJitAsmA64) on Android (TJitAsmAndroid64). Other targets compile the unit
// and make no code (JitSupported False, CreateJitAsm nil).
//
// The model (CreateJitModel, every target) writes no machine code: it keeps
// the operations and runs them itself, in Pascal (Invoke). It is what each
// operation means, for the tests: a backend's code must do what the model
// does, and a core's code run by the model what the core's interpreter does.

interface

{$Q-}
{$R-}

uses
  System.SysUtils;

const
    {$IF (DEFINED(CPUX64) AND (DEFINED(MSWINDOWS) OR DEFINED(LINUX))) OR
    (DEFINED(CPUARM64) AND DEFINED(ANDROID))}
  JitSupported = True;
    {$ELSE}
  JitSupported = False;
    {$ENDIF}

type
  EJitBufferOverflow = class(EInvalidOpException);

  // Registers by role. The fixed ones keep their values across calls: Self
  // and Ctx (a function's two arguments, Enter), S0..S3 (the core's own), S4
  // where the backend has one more (Has). The scratch ones T0..T6 do not; a
  // call returns its result in T0.
  TJitReg = (jrSelf, jrCtx, jrS0, jrS1, jrS2, jrS3, jrT0, jrT1, jrT2, jrT3, jrT4, jrT5, jrT6, jrS4);

  // An operation's width: 8 and 32 bits zero-extend into a register.
  TJitWidth = (jw8, jw32, jw64);

  // An operand: a register, a constant, memory at Reg + Disp, or that address
  // as a value. At most one operand of an operation is in memory; constants
  // fit 32 bits (sign-extended to 64) but in Move to a register.
  TJitOpKind = (okReg, okImm, okMem, okAddr);

  TJitOp = record
    Kind: TJitOpKind;
    Reg: TJitReg;
    Disp: Integer;
    Imm: Int64;
  end;

  TJitAlu = (jaAdd, jaSub, jaAnd, jaOr, jaXor);

  TJitDoubleAlu = (jdAdd, jdSub, jdMul, jdDiv);
  // Left, right logical, right arithmetic (8 bits: as 32).

  TJitShift = (jsShl, jsShr, jsSar);
  // After Branch's comparison of A with B: signed jcLt..jcGe, unsigned
  // jcBelow..jcAboveEq. After BranchTest of A and B: jcEq none of the bits,
  // jcNe some.

  TJitCond = (jcEq, jcNe, jcLt, jcLe, jcGt, jcGe, jcBelow, jcBelowEq, jcAbove, jcAboveEq);

  // Optional volatile 128-bit scratch registers. Ordinary calls invalidate
  // all of them; VectorCall leaves its result in v0 only. No saved-vector
  // state or change to a backend's generated unwind frame is required.
  TJitVector = (jv0, jv1, jv2, jv3);

  TJitVectorValue = packed record
    Lane: array[0..3] of Cardinal;
  end;

  TJitVectorAlu = (jvaAnd, jvaOr, jvaXor);
  // SignZero is the two four-lane masks packed as Sign shl 4 or Zero.
  // The native form requires AVX-512F/DQ/VL and OS mask-register support.
  TJitVectorMask = (jvmSign, jvmZero, jvmSignZero);

  TJitLabel = Integer;

  // Code in one buffer of executable memory, written by the operations
  // below; a backend implements the abstract ones. Offsets are from the
  // buffer's start.
  TJitAsm = class abstract
  private
    FBase: PByte;
    FSize, FUsed, FCodeStart, FFlushed: NativeInt;
    FAuxStart, FAuxUsed, FPrimaryUsed: NativeInt;
    FInAux: Boolean;
    FSealable, FPublished: Boolean;
    // Labels: where each is (-1: not yet), and the jumps to ones not yet
    // bound (their fields). Kept from function to function, so that writing
    // code calls no memory manager once they are long enough.
    // Each unresolved label owns a chain of forward references. Binding
    // walks just that chain, recycling slots for later forward branches.
    type
      TLabelInfo = record
        Target: NativeInt;
        FirstFix: Integer;
      end;

      TJumpFix = record
        Field: NativeInt;
        Next: Integer;
      end;
    var
      FLabels: TArray<TLabelInfo>;
      FFixes: TArray<TJumpFix>;
      FLabelCount, FFixCount, FFreeFix: Integer;
    procedure RequireWritable; inline;
    procedure RequirePublishedEntry(Code: Pointer); inline;
    procedure Fix(Field: NativeInt; L: TJitLabel);
  protected
    // Room's estimates times this (the model's operations take more bytes
    // than instructions).
    FRoomScale: Integer;
    procedure Need(Bytes: NativeInt); inline;
    procedure Emit(const Bytes: array of Byte);
    procedure D(V: Cardinal);
    procedure Q(V: UInt64);
    // The memory: Size bytes, code from CodeStart on.
    function Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte; virtual; abstract;
    procedure Release(Base: PByte); virtual; abstract;
    procedure FlushCode(P: PByte; Len: NativeInt); virtual; abstract;
    procedure MakeExecutable; virtual;
    // A comparison of A with B, a test of A and B; a jump (conditional on
    // the flags they leave) with a field for its target, which the result
    // is; that field's target, set and read.
    procedure EmitCompare(W: TJitWidth; const A, B: TJitOp); virtual; abstract;
    procedure EmitTest(W: TJitWidth; const A, B: TJitOp); virtual; abstract;
    function EmitJumpIf(Cond: TJitCond): NativeInt; virtual; abstract;
    function EmitJump: NativeInt; virtual; abstract;
    procedure PatchJump(Field, Target: NativeInt); virtual; abstract;
    function JumpTargetOf(Field: NativeInt): NativeInt; virtual; abstract;
    // A jump (conditional on the flags) to code written before.
    procedure EmitJumpIfTo(Cond: TJitCond; Target: NativeInt); virtual;
    // BranchTest's test and jump (its field), where a backend has one
    // instruction for some.
    function EmitTestJump(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp): NativeInt; virtual;
    // Whether the backend has a register for S4.
    function HasS4: Boolean; virtual;
  public
    constructor Create(Size: NativeInt; Sealable: Boolean = False);
    destructor Destroy; override;
    // Drops all code.
    procedure Reset;
    function Room(Bytes: NativeInt): Boolean; inline;
    function Here: PByte; inline;
    function Offset: NativeInt; inline;
    procedure ReserveAuxiliary(PrimaryBytes: NativeInt);
    function BeginAuxiliary(Estimate: NativeInt): Boolean;
    procedure EndAuxiliary;
    // Callers must unlink all branches into the auxiliary area first.
    procedure ResetAuxiliary;
    procedure Align(N: Integer);

    // Dst := Src.
    procedure Move(W: TJitWidth; const Dst, Src: TJitOp); virtual; abstract;
    // A 64-bit pointer table: Dst := [Base + Index * 8]. Base and Index
    // are read before Dst changes, including when they share a register.
    procedure LoadIndexedPointer(Dst, Base, Index: TJitReg); virtual; abstract;
    // Load from Base + Index (byte offset) and extend to 64 bits. Dst
    // may alias either address operand.
    procedure LoadIndexed(W: TJitWidth; Dst, Base, Index: TJitReg; Sign: Boolean); virtual;
    // Store Src's low word at Base + Index * 4 + Disp; all roles unchanged.
    procedure StoreIndexedWord(Base, Index, Src: TJitReg; Disp: Integer); virtual; abstract;
    // Store one constant byte at Base + Index + Disp without changing either register.
    procedure StoreIndexedByte(Base, Index: TJitReg; Disp: Integer; Value: Byte); virtual;
    // Dst := Dst op Src.
    procedure Alu(Op: TJitAlu; W: TJitWidth; const Dst, Src: TJitOp); virtual; abstract;
    // Signed 32-bit add/subtract into T0. Branch before committing an
    // overflow, otherwise sign-extend the result. T1 is scratch.
    procedure CheckedAddSub32(Op: TJitAlu; const Src: TJitOp; Overflow: TJitLabel); virtual;
    // Dst := Dst op Src for two memory operands containing IEEE doubles.
    procedure AluDouble(Op: TJitDoubleAlu; const Dst, Src: TJitOp); virtual;
    // Normal single add/sub/mul/div. T0,T1 are the input bits. Returns
    // result bits in T0, inexact (0/1) in T1, preserving T2. Slow for
    // non-normal operands (except additive zero) or a result exponent
    // outside 2..253.
    function HasNormalSingle: Boolean; virtual;
    procedure NormalSingle(Op: TJitDoubleAlu; Slow: TJitLabel); virtual;
    // Compare T0 and T1 into T0, or compute T0 + T1 * T3 with a
    // double intermediate. Both preserve T2. MAC returns inexact in T1.
    procedure CompareSingle(Greater: Boolean; Slow: TJitLabel); virtual;
    procedure AccumulateSingle(Slow: TJitLabel); virtual;
    // T0 between signed 32-bit and single. T1 receives inexact on
    // conversion to single, zero on truncation. Preserve T2.
    procedure ConvertSingle32(ToSingle: Boolean; Slow: TJitLabel); virtual;
    function HasFusedDouble: Boolean; virtual;
    procedure FusedDouble(const Dst, A, B, C: TJitOp); virtual;
    procedure SqrtDouble(const Value: TJitOp); virtual;
    procedure RoundDoubleToSingle(const Value: TJitOp); virtual;
    procedure WidenSwappedSinglePair(const Dest: TJitOp; Value: TJitReg; Special: TJitLabel); virtual;
    procedure StoreSwappedSinglePair(const Dest, Source: TJitOp); virtual;
    procedure FusedSinglePair(const Dest, A, B, C: TJitOp; Broadcast, Subtract, Negate: Boolean; Slow: TJitLabel); virtual;
    procedure WidenSingleToDouble(const Value: TJitOp); virtual;
    procedure Signed32ToDouble(const Dest: TJitOp; Src: TJitReg); virtual;
    procedure DoubleToInt32(Dest: TJitReg; const Src: TJitOp; Nearest: Boolean = False); virtual;
    // Zero-extend the low half of a readable 32-bit memory operand.
    procedure LoadLow16(Dst: TJitReg; const Src: TJitOp); virtual;
    procedure LoadSigned16(Dst: TJitReg; const Src: TJitOp); virtual;
    procedure StoreNative16(const Dest: TJitOp; Src: TJitReg); virtual;
    procedure ByteSwap32(Reg: TJitReg); virtual;
    procedure ByteSwap64(Reg: TJitReg); virtual;
    procedure LoadBE16(Dst: TJitReg; const Src: TJitOp; Signed: Boolean); virtual;
    procedure Multiply32(Dst, Src: TJitReg); virtual;
    procedure Multiply64(Dst, Src: TJitReg); virtual;
    // Divide T0 by T1 and return the quotient in T0. The caller guards
    // divide-by-zero and signed overflow. T2 is scratch.
    procedure Divide32(Signed: Boolean); virtual;
    procedure DivideUnsigned64; virtual;
    procedure CountLeadingZeros32(Reg: TJitReg); virtual;
    // Shift a register other than T1 by the low five bits of T1.
    procedure Shift32ByT1(Op: TJitShift; Dst: TJitReg); virtual;
    // Store Src / 2^Fraction as a single. Src is scratch and cannot address Dst.
    procedure StoreFixed32(const Dst: TJitOp; Src: TJitReg; Fraction: Integer); virtual;
    procedure Shift(Op: TJitShift; W: TJitWidth; Dst: TJitReg; Count: Integer); virtual; abstract;
    // Shift by the low five (32-bit) or six (64-bit) bits of T1.
    procedure ShiftVariable(Op: TJitShift; W: TJitWidth; Dst: TJitReg); virtual; abstract;
    // Dst := its low W bits sign-extended to 64.
    procedure SignExtend(W: TJitWidth; Dst: TJitReg); virtual; abstract;
    // A routine with up to four arguments (pointer-sized; memory ones read as
    // 64 bits); its result in T0, the scratch registers changed.
    procedure Call(Routine: Pointer; const Args: array of TJitOp); virtual; abstract;
    // As Call, the routine's address read from memory operand Routine (its
    // register not one the arguments change).
    procedure CallAt(const Routine: TJitOp; const Args: array of TJitOp); virtual; abstract;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
    // Architecture-specific native leaf instructions and their own flags.
    // They use the same arena, labels, unwind frame and publication as
    // the ordinary backend, and are unavailable on the portable model.
    procedure EmitX64Bytes(const Bytes: array of Byte);
    procedure EmitX64DWord(Value: Cardinal);
    procedure BranchOnFlags(Cond: TJitCond; L: TJitLabel);
{$ENDIF}
    // Optional vector operations; test HasVectors before emitting them.
    // Memory operands cover 16 bytes, unaligned accesses are allowed. A
    // store's mask uses bit K for lane K, with zero meaning no memory access.
    function HasVectors: Boolean; virtual;
    procedure VectorLoad(Dst: TJitVector; const Src: TJitOp); virtual;
    procedure VectorStore(const Dst: TJitOp; Src: TJitVector; Mask: Byte = 15); virtual;
    // Unaligned full vectors at Base + Index * 8. All integer roles stay.
    procedure VectorLoadIndexed(Dst: TJitVector; Base, Index: TJitReg); virtual;
    procedure VectorStoreIndexed(Base, Index: TJitReg; Src: TJitVector); virtual;
    procedure VectorBroadcast(Dst: TJitVector; const Src: TJitOp); virtual;
    procedure VectorShuffle(Dst, Src: TJitVector; Pattern: Byte); virtual;
    // Low two lanes from Dst, high two from Src, selected by Pattern.
    procedure VectorShufflePair(Dst, Src: TJitVector; Pattern: Byte); virtual;
    procedure VectorAlu(Op: TJitVectorAlu; Dst, Src: TJitVector); virtual;
    procedure VectorMask(Op: TJitVectorMask; Dst: TJitReg; Src: TJitVector); virtual;
    // NativeRoutine's backend-specific ABI receives v0/v1 plus Context in
    // its first integer argument, returning v0 and an integer in T0. The
    // model uses ModelRoutine(const A,B:128-bit; Context:pointer; out R).
    // Both routines may clobber all scratch integer/vector registers.
    procedure VectorCall(NativeRoutine, ModelRoutine: Pointer; const Context: TJitOp); virtual;
    // As VectorCall, the native routine's address read from memory operand
    // NativeRoutine (its register not the argument's).
    procedure VectorCallAt(const NativeRoutine: TJitOp; ModelRoutine: Pointer; const Context: TJitOp); virtual;
    // Optional kept vector registers. The stable prefix survives ABI calls;
    // callers requesting volatile slots must manage their helper clobbers.
    // Only code run by InvokeKeeping may use them.
    function VectorKeepCount: Integer; virtual;
    function VectorStableKeepCount: Integer; virtual;
    procedure VectorKeep(Slot: Integer; Src: TJitVector); virtual;
    procedure VectorTake(Dst: TJitVector; Slot: Integer); virtual;
    procedure VectorStoreKept(const Dst: TJitOp; Slot: Integer); virtual;
    // VectorBlend: Dst's lanes in Mask (bit K lane K) from Src.
    procedure VectorBlend(Dst, Src: TJitVector; Mask: Byte); virtual;
    // A function's start: the fixed registers saved, Self and Ctx from its
    // two arguments. Its end: Value as its result, the fixed registers as
    // they were, back to its caller.
    procedure Enter; virtual; abstract;
    procedure Leave(const Value: TJitOp); virtual; abstract;
    // The start of a function of four arguments shared by many: as Enter,
    // then its fourth argument in T1 and on to the address in its third
    // (code that ends with Leave).
    procedure EnterJump; virtual; abstract;
    // To the address in Target.
    procedure JumpIndirect(const Target: TJitOp); virtual; abstract;
    // Whether role R has a register here.
    function Has(R: TJitReg): Boolean;
    // A hint before any code is written: Self's fields from Disp on are used
    // often (a backend with short displacements keeps a register there).
    procedure AddWindow(Disp: Integer); virtual;

    // Labels within the function being written; ForgetLabels before the next
    // (all of them bound by then).
    function NewLabel: TJitLabel;
    // Whether emitted code is still waiting for this label to be bound.
    function LabelPending(L: TJitLabel): Boolean;
    procedure Bind(L: TJitLabel);
    procedure ForgetLabels;
    procedure Branch(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp; L: TJitLabel);
    procedure BranchTest(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp; L: TJitLabel);
    procedure Jump(L: TJitLabel);
    // To code written before (its offset).
    procedure BranchTo(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp; Target: NativeInt);
    procedure JumpTo(Target: NativeInt);
    // A jump to code written before that can be pointed elsewhere later
    // (Redirect): its site.
    function JumpSite(Target: NativeInt): NativeInt;
    // A redirectable jump to the next instruction in unpublished code.
    // The enclosing block's Flush covers its initial target.
    function FallthroughSite: NativeInt;
    function SiteTarget(Site: NativeInt): NativeInt;
    procedure Redirect(Site, Target: NativeInt);
    // The code written since the last Flush made ready to run.
    procedure Flush;
    // Finalizes a sealable buffer. Its code is immutable after publication.
    procedure Publish;
    // Runs the function at Code (written with Enter or EnterJump) with four
    // pointer-sized arguments (unused ones ignored): its result.
    function Invoke(Code: Pointer; A0, A1, A2, A3: NativeUInt): NativeInt; virtual;
    // As Invoke, for code that may change the kept vector registers.
    function InvokeKeeping(Code: Pointer; A0, A1: NativeUInt): NativeInt; virtual;
    property Size: NativeInt read FSize;
    property Base: PByte read FBase;
  end;

function JReg(Reg: TJitReg): TJitOp; inline;

function JImm(Value: Int64): TJitOp; inline;

function JMem(Base: TJitReg; Disp: Integer): TJitOp; inline;

function JAddr(Base: TJitReg; Disp: Integer): TJitOp; inline;

const
  JSelf: TJitOp = (Kind: okReg; Reg: jrSelf);
  JCtx: TJitOp = (Kind: okReg; Reg: jrCtx);
  JS0: TJitOp = (Kind: okReg; Reg: jrS0);
  JS1: TJitOp = (Kind: okReg; Reg: jrS1);
  JS2: TJitOp = (Kind: okReg; Reg: jrS2);
  JS3: TJitOp = (Kind: okReg; Reg: jrS3);
  JS4: TJitOp = (Kind: okReg; Reg: jrS4);
  JT0: TJitOp = (Kind: okReg; Reg: jrT0);
  JT1: TJitOp = (Kind: okReg; Reg: jrT1);
  JT2: TJitOp = (Kind: okReg; Reg: jrT2);
  JT3: TJitOp = (Kind: okReg; Reg: jrT3);
  JT4: TJitOp = (Kind: okReg; Reg: jrT4);
  JT5: TJitOp = (Kind: okReg; Reg: jrT5);
  JT6: TJitOp = (Kind: okReg; Reg: jrT6);

// This target's code generator with Size bytes of code (nil: none here).
function CreateJitAsm(Size: NativeInt; ExtraSaved: Boolean = False; MixedKeep: Boolean = False): TJitAsm;

// Win64 buffer with separate write and execute phases. Nil where unavailable.
function CreateJitSealableAsm(Size: NativeInt): TJitAsm;

// AAPCS64 leaf routines: no calls or EnterJump. On Win64, Compact uses only
// Self, Ctx and T0..T3, with constant shifts and no calls or stack frame.
function CreateJitLeafAsm(Size: NativeInt; Compact: Boolean = False): TJitAsm;

// The model (every target), with Size bytes for its operations.
function CreateJitModel(Size: NativeInt): TJitAsm;

implementation

{$IF JitSupported}
  {$IFDEF MSWINDOWS}
uses
  Winapi.Windows;
  {$ELSE}

uses
  Posix.SysMman;
  {$ENDIF}
{$ENDIF}

function JReg(Reg: TJitReg): TJitOp;
begin
  Result := Default(TJitOp);
  Result.Kind := okReg;
  Result.Reg := Reg;
end;

function JImm(Value: Int64): TJitOp;
begin
  Result := Default(TJitOp);
  Result.Kind := okImm;
  Result.Imm := Value;
end;

function JMem(Base: TJitReg; Disp: Integer): TJitOp;
begin
  Result := Default(TJitOp);
  Result.Kind := okMem;
  Result.Reg := Base;
  Result.Disp := Disp;
end;

function JAddr(Base: TJitReg; Disp: Integer): TJitOp;
begin
  Result := Default(TJitOp);
  Result.Kind := okAddr;
  Result.Reg := Base;
  Result.Disp := Disp;
end;

{ TJitAsm }

constructor TJitAsm.Create(Size: NativeInt; Sealable: Boolean);
begin
  inherited Create;
  FSealable := Sealable;
  FRoomScale := 1;
  FSize := Size;
  FBase := Allocate(Size, FCodeStart);
  Reset;
end;

destructor TJitAsm.Destroy;
begin
  if FBase <> nil then
    Release(FBase);
  inherited;
end;

procedure TJitAsm.Reset;
begin
  RequireWritable;
  FUsed := FCodeStart;
  FFlushed := FCodeStart;
  FInAux := False;
  FAuxUsed := FAuxStart;
  FLabelCount := 0;
  FFixCount := 0;
  FFreeFix := -1;
end;

procedure TJitAsm.EmitJumpIfTo(Cond: TJitCond; Target: NativeInt);
begin
  PatchJump(EmitJumpIf(Cond), Target);
end;

function TJitAsm.EmitTestJump(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp): NativeInt;
begin
  EmitTest(W, A, B);
  Result := EmitJumpIf(Cond);
end;

function TJitAsm.HasS4: Boolean;
begin
  Result := False;
end;

function TJitAsm.Has(R: TJitReg): Boolean;
begin
  Result := (R <> jrS4) or HasS4;
end;

procedure TJitAsm.LoadIndexed(W: TJitWidth; Dst, Base, Index: TJitReg; Sign: Boolean);
begin
  if Dst = Index then
    Alu(jaAdd, jw64, JReg(Dst), JReg(Base))
  else
  begin
    Move(jw64, JReg(Dst), JReg(Base));
    Alu(jaAdd, jw64, JReg(Dst), JReg(Index));
  end;
  Move(W, JReg(Dst), JMem(Dst, 0));
  if Sign and (W <> jw64) then
    SignExtend(W, Dst);
end;

procedure TJitAsm.StoreIndexedByte(Base, Index: TJitReg; Disp: Integer; Value: Byte);
begin
  raise EInvalidOpException.Create('JIT: indexed byte store unavailable');
end;

procedure TJitAsm.CheckedAddSub32(Op: TJitAlu; const Src: TJitOp; Overflow: TJitLabel);
begin
  Assert(Op in [jaAdd, jaSub]);
  Move(jw32, JT1, Src);
  SignExtend(jw32, jrT0);
  SignExtend(jw32, jrT1);
  Alu(Op, jw64, JT0, JT1);
  Move(jw64, JT1, JT0);
  SignExtend(jw32, jrT1);
  Branch(jcNe, jw64, JT0, JT1, Overflow);
end;

procedure TJitAsm.AddWindow(Disp: Integer);
begin
end;

function TJitAsm.HasVectors: Boolean;
begin
  Result := False;
end;

procedure VectorUnsupported;
begin
  raise EInvalidOpException.Create('JIT: vector scratch registers are unavailable');
end;

procedure TJitAsm.VectorLoad(Dst: TJitVector; const Src: TJitOp);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorStore(const Dst: TJitOp; Src: TJitVector; Mask: Byte);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorLoadIndexed(Dst: TJitVector; Base, Index: TJitReg);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorStoreIndexed(Base, Index: TJitReg; Src: TJitVector);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorBroadcast(Dst: TJitVector; const Src: TJitOp);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorShuffle(Dst, Src: TJitVector; Pattern: Byte);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorShufflePair(Dst, Src: TJitVector; Pattern: Byte);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorAlu(Op: TJitVectorAlu; Dst, Src: TJitVector);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorMask(Op: TJitVectorMask; Dst: TJitReg; Src: TJitVector);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorCall(NativeRoutine, ModelRoutine: Pointer; const Context: TJitOp);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorCallAt(const NativeRoutine: TJitOp; ModelRoutine: Pointer; const Context: TJitOp);
begin
  VectorUnsupported;
end;

function TJitAsm.VectorKeepCount: Integer;
begin
  Result := 0;
end;

function TJitAsm.VectorStableKeepCount: Integer;
begin
  Result := VectorKeepCount;
end;

procedure TJitAsm.VectorKeep(Slot: Integer; Src: TJitVector);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorTake(Dst: TJitVector; Slot: Integer);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorStoreKept(const Dst: TJitOp; Slot: Integer);
begin
  VectorUnsupported;
end;

procedure TJitAsm.VectorBlend(Dst, Src: TJitVector; Mask: Byte);
begin
  VectorUnsupported;
end;

function TJitAsm.Room(Bytes: NativeInt): Boolean;
begin
  var Limit := FSize;
  if (FAuxStart <> 0) and not FInAux then
    Limit := FAuxStart;
  Result := (FBase <> nil) and not FPublished and (Bytes >= 0) and (Bytes <= (Limit - FUsed) div FRoomScale);
end;

procedure TJitAsm.RequireWritable;
begin
  if FPublished then
    raise EInvalidOpException.Create('JIT: code is already published');
end;

// An optional second part of the same executable mapping. Compilation in
// it never consumes the ordinary code budget; branches use the same base.
procedure TJitAsm.ReserveAuxiliary(PrimaryBytes: NativeInt);
begin
  RequireWritable;
  if (FUsed <> FCodeStart)
    or (FAuxStart <> 0)
    or (PrimaryBytes <= FCodeStart)
    or (PrimaryBytes >= FSize)
    or ((PrimaryBytes and 15) <> 0) then
    raise EInvalidOpException.Create('JIT: invalid auxiliary reservation');
  FAuxStart := PrimaryBytes;
  FAuxUsed := PrimaryBytes;
end;

function TJitAsm.BeginAuxiliary(Estimate: NativeInt): Boolean;
begin
  Result := False;
  if FPublished or FInAux
    or (FAuxStart = 0)
    or (Estimate <= 0)
    or (FFixCount <> 0)
    or (Estimate > (FSize - FAuxUsed) div FRoomScale) then
    Exit;
  Flush;
  FPrimaryUsed := FUsed;
  FUsed := FAuxUsed;
  FFlushed := FAuxUsed;
  FInAux := True;
  Result := True;
end;

procedure TJitAsm.EndAuxiliary;
begin
  if not FInAux then
    raise EInvalidOpException.Create('JIT: no active auxiliary section');
  try
    if FFixCount <> 0 then
      raise EInvalidOpException.Create('JIT: unbound auxiliary target');
    Flush;
    FAuxUsed := FUsed;
  finally
    FUsed := FPrimaryUsed;
    FFlushed := FPrimaryUsed;
    FInAux := False;
  end;
end;

procedure TJitAsm.ResetAuxiliary;
begin
  RequireWritable;
  if FInAux or (FAuxStart = 0) or (FFixCount <> 0) then
    raise EInvalidOpException.Create('JIT: auxiliary section cannot be reset');
  FAuxUsed := FAuxStart;
end;

procedure TJitAsm.Need(Bytes: NativeInt);
begin
  RequireWritable;
  var Limit := FSize;
  if (FAuxStart <> 0) and not FInAux then
    Limit := FAuxStart;
  if (Bytes < 0) or (Bytes > Limit - FUsed) then
    raise EJitBufferOverflow.Create('JIT buffer overflow');
end;

function TJitAsm.Here: PByte;
begin
  Result := FBase + FUsed;
end;

function TJitAsm.Offset: NativeInt;
begin
  Result := FUsed;
end;

procedure TJitAsm.Align(N: Integer);
begin
  // (Filled with a breakpoint, never run.)
  // Alignment is a power of two. Keep the original mask semantics for
  // other arguments to this shared assembler.
  if (N <= 0) or (N and (N - 1) <> 0) then
  begin
    while (FUsed and (N - 1)) <> 0 do
      Emit([$CC]);
    Exit;
  end;
  var Padding := (-FUsed) and NativeInt(N - 1);
  if Padding <> 0 then
  begin
    Need(Padding);
    FillChar(FBase[FUsed], Padding, $CC);
    Inc(FUsed, Padding);
  end;
end;

procedure TJitAsm.Emit(const Bytes: array of Byte);
begin
  Need(Length(Bytes));
  case Length(Bytes) of
    0:
      Exit;
    1:
      FBase[FUsed] := Bytes[0];
    2:
      PWord(@FBase[FUsed])^ := PWord(@Bytes[0])^;
  else
    System.Move(Bytes[0], FBase[FUsed], Length(Bytes));
  end;
  Inc(FUsed, Length(Bytes));
end;

procedure TJitAsm.D(V: Cardinal);
begin
  Need(4);
  PCardinal(@FBase[FUsed])^ := V;
  Inc(FUsed, 4);
end;

procedure TJitAsm.Q(V: UInt64);
begin
  Need(8);
  PUInt64(@FBase[FUsed])^ := V;
  Inc(FUsed, 8);
end;

function TJitAsm.NewLabel: TJitLabel;
begin
  if FLabelCount = Length(FLabels) then
    SetLength(FLabels, FLabelCount * 2 + 64);
  FLabels[FLabelCount].Target := -1;
  FLabels[FLabelCount].FirstFix := -1;
  Result := FLabelCount;
  Inc(FLabelCount);
end;

function TJitAsm.LabelPending(L: TJitLabel): Boolean;
begin
  Result := (L >= 0) and (L < FLabelCount) and (FLabels[L].FirstFix >= 0);
end;

procedure TJitAsm.Fix(Field: NativeInt; L: TJitLabel);
begin
  if FLabels[L].Target >= 0 then
  begin
    PatchJump(Field, FLabels[L].Target);
    Exit;
  end;
  var Slot := FFreeFix;
  if Slot >= 0 then
    FFreeFix := FFixes[Slot].Next
  else
  begin
    // With no holes, live references occupy the entire prefix.
    Slot := FFixCount;
    if Slot = Length(FFixes) then
      SetLength(FFixes, Slot * 2 + 64);
  end;
  FFixes[Slot].Field := Field;
  FFixes[Slot].Next := FLabels[L].FirstFix;
  FLabels[L].FirstFix := Slot;
  Inc(FFixCount);
end;

procedure TJitAsm.Bind(L: TJitLabel);
begin
  RequireWritable;
  FLabels[L].Target := FUsed;
  var Slot := FLabels[L].FirstFix;
  while Slot >= 0 do
  begin
    PatchJump(FFixes[Slot].Field, FUsed);
    var Next := FFixes[Slot].Next;
    FLabels[L].FirstFix := Next;
    FFixes[Slot].Next := FFreeFix;
    FFreeFix := Slot;
    Dec(FFixCount);
    Slot := Next;
  end;
end;

procedure TJitAsm.ForgetLabels;
begin
  if FFixCount <> 0 then
    raise EInvalidOpException.Create('JIT: a jump to a label not bound');
  FLabelCount := 0;
end;

procedure TJitAsm.Branch(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp; L: TJitLabel);
begin
  EmitCompare(W, A, B);
  Fix(EmitJumpIf(Cond), L);
end;

procedure TJitAsm.BranchTest(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp; L: TJitLabel);
begin
  Fix(EmitTestJump(Cond, W, A, B), L);
end;

procedure TJitAsm.Jump(L: TJitLabel);
begin
  Fix(EmitJump, L);
end;

procedure TJitAsm.BranchTo(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp; Target: NativeInt);
begin
  EmitCompare(W, A, B);
  EmitJumpIfTo(Cond, Target);
end;

procedure TJitAsm.JumpTo(Target: NativeInt);
begin
  PatchJump(EmitJump, Target);
end;

function TJitAsm.JumpSite(Target: NativeInt): NativeInt;
begin
  Result := EmitJump;
  PatchJump(Result, Target);
end;

function TJitAsm.FallthroughSite: NativeInt;
begin
  Result := EmitJump;
  PatchJump(Result, FUsed);
end;

function TJitAsm.SiteTarget(Site: NativeInt): NativeInt;
begin
  Result := JumpTargetOf(Site);
end;

procedure TJitAsm.Redirect(Site, Target: NativeInt);
begin
  RequireWritable;
  // (Code that may be running: the field is written at once.)
  PatchJump(Site, Target);
  FlushCode(FBase + Site, 4);
end;

procedure TJitAsm.Flush;
begin
  if FUsed > FFlushed then
    FlushCode(FBase + FFlushed, FUsed - FFlushed);
  FFlushed := FUsed;
end;

procedure TJitAsm.AluDouble(Op: TJitDoubleAlu; const Dst, Src: TJitOp);
begin
  raise EInvalidOpException.Create('JIT: double arithmetic is unsupported on this backend');
end;

function TJitAsm.HasNormalSingle: Boolean;
begin
  Result := False;
end;

procedure TJitAsm.NormalSingle(Op: TJitDoubleAlu; Slow: TJitLabel);
begin
  raise EInvalidOpException.Create('Normal single arithmetic unavailable');
end;

procedure TJitAsm.CompareSingle(Greater: Boolean; Slow: TJitLabel);
begin
  raise EInvalidOpException.Create('Single comparison unavailable');
end;

procedure TJitAsm.AccumulateSingle(Slow: TJitLabel);
begin
  raise EInvalidOpException.Create('Single multiply-accumulate unavailable');
end;

procedure TJitAsm.ConvertSingle32(ToSingle: Boolean; Slow: TJitLabel);
begin
  raise EInvalidOpException.Create('Single conversion unavailable');
end;

function TJitAsm.HasFusedDouble: Boolean;
begin
  Result := False;
end;

procedure TJitAsm.FusedDouble(const Dst, A, B, C: TJitOp);
begin
  raise EInvalidOpException.Create('JIT: fused double arithmetic is unavailable');
end;

procedure TJitAsm.SqrtDouble(const Value: TJitOp);
begin
  raise EInvalidOpException.Create('JIT: double square root is unavailable on this backend');
end;

procedure TJitAsm.RoundDoubleToSingle(const Value: TJitOp);
begin
  raise EInvalidOpException.Create('JIT: floating-point narrowing is unavailable on this backend');
end;

procedure TJitAsm.WidenSwappedSinglePair(const Dest: TJitOp; Value: TJitReg; Special: TJitLabel);
begin
  raise EInvalidOpException.Create('JIT: unsupported packed single load');
end;

procedure TJitAsm.StoreSwappedSinglePair(const Dest, Source: TJitOp);
begin
  raise EInvalidOpException.Create('JIT: unsupported packed single store');
end;

procedure TJitAsm.FusedSinglePair(const Dest, A, B, C: TJitOp; Broadcast, Subtract, Negate: Boolean; Slow: TJitLabel);
begin
  raise EInvalidOpException.Create('JIT: unsupported packed multiply-add');
end;

procedure TJitAsm.WidenSingleToDouble(const Value: TJitOp);
begin
  raise EInvalidOpException.Create('JIT: floating-point widening is unavailable on this backend');
end;

procedure TJitAsm.Signed32ToDouble(const Dest: TJitOp; Src: TJitReg);
begin
  raise EInvalidOpException.Create('JIT: integer-to-double conversion is unavailable on this backend');
end;

procedure TJitAsm.DoubleToInt32(Dest: TJitReg; const Src: TJitOp; Nearest: Boolean);
begin
  raise EInvalidOpException.Create('JIT: double-to-integer conversion is unavailable on this backend');
end;

procedure TJitAsm.LoadLow16(Dst: TJitReg; const Src: TJitOp);
begin
  Move(jw32, JReg(Dst), Src);
  Alu(jaAnd, jw32, JReg(Dst), JImm($FFFF));
end;

procedure TJitAsm.LoadSigned16(Dst: TJitReg; const Src: TJitOp);
begin
  raise EInvalidOpException.Create('JIT: signed native word load is unavailable on this backend');
end;

procedure TJitAsm.StoreNative16(const Dest: TJitOp; Src: TJitReg);
begin
  raise EInvalidOpException.Create('JIT: 16-bit native store is unavailable on this backend');
end;

procedure TJitAsm.ByteSwap32(Reg: TJitReg);
begin
  raise EInvalidOpException.Create('JIT: byte swap is unavailable on this backend');
end;

procedure TJitAsm.ByteSwap64(Reg: TJitReg);
begin
  raise EInvalidOpException.Create('JIT: 64-bit byte swap is unavailable on this backend');
end;

procedure TJitAsm.LoadBE16(Dst: TJitReg; const Src: TJitOp; Signed: Boolean);
begin
  raise EInvalidOpException.Create('JIT: big-endian word load is unavailable on this backend');
end;

procedure TJitAsm.Multiply32(Dst, Src: TJitReg);
begin
  raise EInvalidOpException.Create('JIT: integer multiply is unavailable on this backend');
end;

procedure TJitAsm.Multiply64(Dst, Src: TJitReg);
begin
  raise EInvalidOpException.Create('JIT: 64-bit integer multiply is unavailable on this backend');
end;

procedure TJitAsm.Divide32(Signed: Boolean);
begin
  raise EInvalidOpException.Create('JIT: integer division is unavailable on this backend');
end;

procedure TJitAsm.DivideUnsigned64;
begin
  raise EInvalidOpException.Create('JIT: 64-bit integer division is unavailable on this backend');
end;

procedure TJitAsm.CountLeadingZeros32(Reg: TJitReg);
begin
  raise EInvalidOpException.Create('JIT: leading-zero count is unavailable on this backend');
end;

procedure TJitAsm.Shift32ByT1(Op: TJitShift; Dst: TJitReg);
begin
  raise EInvalidOpException.Create('JIT: variable shift is unavailable on this backend');
end;

procedure TJitAsm.StoreFixed32(const Dst: TJitOp; Src: TJitReg; Fraction: Integer);
begin
  raise EInvalidOpException.Create('JIT: fixed-point conversion is unavailable on this backend');
end;

procedure TJitAsm.MakeExecutable;
begin
  raise EInvalidOpException.Create('JIT: publishing code is unsupported on this backend');
end;

procedure TJitAsm.Publish;
begin
  if FPublished then
    Exit;
  if not FSealable then
    raise EInvalidOpException.Create('JIT: this buffer is mutable');
  if FInAux or (FFixCount <> 0) or ((FUsed = FCodeStart) and (FAuxUsed = FAuxStart)) then
    raise EInvalidOpException.Create('JIT: incomplete code');
  Flush;
  MakeExecutable;
  FPublished := True;
end;

procedure TJitAsm.RequirePublishedEntry(Code: Pointer);
begin
  if not FSealable then
    Exit;
  var Address := NativeUInt(Code);
  if FPublished and
    (((Address >= NativeUInt(FBase + FCodeStart)) and (Address < NativeUInt(FBase + FUsed))) or
    ((Address >= NativeUInt(FBase + FAuxStart)) and (Address < NativeUInt(FBase + FAuxUsed)))) then
    Exit;
  raise EInvalidOpException.Create('JIT: entry point is outside published code');
end;

function TJitAsm.Invoke(Code: Pointer; A0, A1, A2, A3: NativeUInt): NativeInt;
type
  TJitFunction = function(A0, A1, A2, A3: NativeUInt): NativeInt;
begin
  RequirePublishedEntry(Code);
  Result := TJitFunction(Code)(A0, A1, A2, A3);
end;

function TJitAsm.InvokeKeeping(Code: Pointer; A0, A1: NativeUInt): NativeInt;
begin
  Result := Invoke(Code, A0, A1, 0, 0);
end;

{ x64 }

const
  rAX = 0;
  rCX = 1;
  rDX = 2;
  rBX = 3;
  rSP = 4;
  rBP = 5;
  rSI = 6;
  rDI = 7;
  r8 = 8;
  r9 = 9;
  r10 = 10;
  r11 = 11;
  r12 = 12;
  r13 = 13;
  r14 = 14;
  r15 = 15;

type
  // An operand with x64 register numbers.
  TX64Op = record
    Kind: TJitOpKind;
    Reg: Integer;
    Disp: Integer;
    Imm: Int64;
  end;

  // TJitAsm's operations as x64 instructions. The calling convention (each
  // role's register and the arguments', a function's frame and its unwind
  // data) and the memory are a subclass's.
  TJitAsmX64 = class abstract(TJitAsm)
  protected
    FPhys: array[TJitReg] of Byte;
    FArgs: array[0..3] of Byte;
    function X(const Op: TJitOp): TX64Op;
    procedure ModRM(W64: Boolean; const Opcode: array of Byte; RegField: Integer; ByteReg: Boolean; const RM: TX64Op; ByteRM: Boolean);
    procedure LoadImm(W: TJitWidth; Reg: Integer; Value: Int64);
    procedure AluImmediate(W: TJitWidth; const Dst: TX64Op; Extension: Integer; Value: Int64);
    procedure MoveX(W: TJitWidth; const Dst, Src: TX64Op);
    procedure LoadSIB(W: TJitWidth; Dst, Base, Index: TJitReg; Sign: Boolean; Scale: Byte);
    procedure MoveArgs(const Args: array of TJitOp);
    procedure EmitCompare(W: TJitWidth; const A, B: TJitOp); override;
    procedure EmitTest(W: TJitWidth; const A, B: TJitOp); override;
    function EmitJumpIf(Cond: TJitCond): NativeInt; override;
    function EmitJump: NativeInt; override;
    procedure PatchJump(Field, Target: NativeInt); override;
    function JumpTargetOf(Field: NativeInt): NativeInt; override;
  public
    procedure Move(W: TJitWidth; const Dst, Src: TJitOp); override;
    procedure LoadIndexed(W: TJitWidth; Dst, Base, Index: TJitReg; Sign: Boolean); override;
    procedure LoadIndexedPointer(Dst, Base, Index: TJitReg); override;
    procedure StoreIndexedWord(Base, Index, Src: TJitReg; Disp: Integer); override;
    procedure StoreIndexedByte(Base, Index: TJitReg; Disp: Integer; Value: Byte); override;
    procedure Alu(Op: TJitAlu; W: TJitWidth; const Dst, Src: TJitOp); override;
    procedure CheckedAddSub32(Op: TJitAlu; const Src: TJitOp; Overflow: TJitLabel); override;
    procedure AluDouble(Op: TJitDoubleAlu; const Dst, Src: TJitOp); override;
    function HasFusedDouble: Boolean; override;
    procedure FusedDouble(const Dst, A, B, C: TJitOp); override;
    procedure SqrtDouble(const Value: TJitOp); override;
    procedure RoundDoubleToSingle(const Value: TJitOp); override;
    procedure WidenSwappedSinglePair(const Dest: TJitOp; Value: TJitReg; Special: TJitLabel); override;
    procedure StoreSwappedSinglePair(const Dest, Source: TJitOp); override;
    procedure FusedSinglePair(const Dest, A, B, C: TJitOp; Broadcast, Subtract, Negate: Boolean; Slow: TJitLabel); override;
    procedure WidenSingleToDouble(const Value: TJitOp); override;
    procedure Signed32ToDouble(const Dest: TJitOp; Src: TJitReg); override;
    procedure DoubleToInt32(Dest: TJitReg; const Src: TJitOp; Nearest: Boolean = False); override;
    procedure LoadLow16(Dst: TJitReg; const Src: TJitOp); override;
    procedure LoadSigned16(Dst: TJitReg; const Src: TJitOp); override;
    procedure StoreNative16(const Dest: TJitOp; Src: TJitReg); override;
    procedure ByteSwap32(Reg: TJitReg); override;
    procedure ByteSwap64(Reg: TJitReg); override;
    procedure LoadBE16(Dst: TJitReg; const Src: TJitOp; Signed: Boolean); override;
    procedure Multiply32(Dst, Src: TJitReg); override;
    procedure Multiply64(Dst, Src: TJitReg); override;
    procedure Divide32(Signed: Boolean); override;
    procedure DivideUnsigned64; override;
    procedure CountLeadingZeros32(Reg: TJitReg); override;
    procedure Shift32ByT1(Op: TJitShift; Dst: TJitReg); override;
    procedure StoreFixed32(const Dst: TJitOp; Src: TJitReg; Fraction: Integer); override;
    procedure Shift(Op: TJitShift; W: TJitWidth; Dst: TJitReg; Count: Integer); override;
    procedure ShiftVariable(Op: TJitShift; W: TJitWidth; Dst: TJitReg); override;
    procedure SignExtend(W: TJitWidth; Dst: TJitReg); override;
    procedure Call(Routine: Pointer; const Args: array of TJitOp); override;
    procedure CallAt(const Routine: TJitOp; const Args: array of TJitOp); override;
    procedure JumpIndirect(const Target: TJitOp); override;
    procedure EnterJump; override;
  end;

const
  // TJitAlu: the /digit of op r/m, imm32 (81 /digit), and op r/m, r (op r,
  // r/m is 2 more; the byte forms 1 less).
  AluExt: array[TJitAlu] of Byte = (0, 5, 4, 1, 6);
  AluToRM: array[TJitAlu] of Byte = ($01, $29, $21, $09, $31);
  CondCode: array[TJitCond] of Byte = ($4, $5, $C, $E, $F, $D, $2, $6, $7, $3);

function X64Reg(Reg: Integer): TX64Op;
begin
  Result := Default(TX64Op);
  Result.Kind := okReg;
  Result.Reg := Reg;
end;

function Imm32(Value: Int64; W: TJitWidth): Cardinal;
begin
  // As a 32-bit immediate: sign-extended to 64 bits, or for a 32-bit
  // operation any 32-bit value.
  if (Value >= -Int64($80000000)) and (Value <= $7FFFFFFF) then
    Exit(Cardinal(Integer(Value)));
  if (W <> jw64) and (Value >= 0) and (Value <= $FFFFFFFF) then
    Exit(Cardinal(Value));
  raise EInvalidOpException.Create('JIT: a constant out of range');
end;

function TJitAsmX64.X(const Op: TJitOp): TX64Op;
begin
  if (Op.Kind <> okImm) and (Op.Reg = jrS4) and not HasS4 then
    raise EInvalidOpException.Create('JIT: no S4 here');
  Result.Kind := Op.Kind;
  Result.Reg := FPhys[Op.Reg];
  Result.Disp := Op.Disp;
  Result.Imm := Op.Imm;
end;

procedure TJitAsmX64.ModRM(W64: Boolean; const Opcode: array of Byte; RegField: Integer; ByteReg: Boolean; const RM: TX64Op; ByteRM: Boolean);
begin
  // REX: W for 64 bits, R and B for registers 8..15, a plain one for the byte
  // registers SPL..DIL (ByteReg, ByteRM: the operand is a byte register).
  // Base-relative memory uses a SIB byte for RSP and R12.
  var Rex: Byte := $40;
  if W64 then
    Rex := Rex or 8;
  if RegField >= 8 then
    Rex := Rex or 4;
  if RM.Reg >= 8 then
    Rex := Rex or 1;
  var Plain := (ByteReg and (RegField in [4..7])) or (ByteRM and (RM.Kind = okReg) and (RM.Reg in [4..7]));
  var Prefix := (Rex <> $40) or Plain;
  var BaseReg := RM.Reg and 7;
  var SIB := (RM.Kind <> okReg) and (BaseReg = rSP);
  var Mode: Byte;
  var DispBytes := 0;
  if RM.Kind = okReg then
    Mode := $C0
  else if (RM.Disp = 0) and (BaseReg <> rBP) then
    Mode := 0
  else if (RM.Disp >= -128) and (RM.Disp <= 127) then
  begin
    Mode := $40;
    DispBytes := 1;
  end
  else
  begin
    Mode := $80;
    DispBytes := 4;
  end;

  // Reserve exactly the bytes to be written, including the optional
  // prefix, SIB and displacement. No padding or speculative wide stores.
  var Size := Length(Opcode) + 1 + Ord(Prefix) + Ord(SIB) + DispBytes;
  Need(Size);
  var P := FBase + FUsed;
  if Prefix then
  begin
    P^ := Rex;
    Inc(P);
  end;
  case Length(Opcode) of
    1:
      P^ := Opcode[0];
    2:
      PWord(P)^ := PWord(@Opcode[0])^;
  else
    System.Move(Opcode[0], P^, Length(Opcode));
  end;
  Inc(P, Length(Opcode));
  P^ := Mode or ((RegField and 7) shl 3) or BaseReg;
  Inc(P);
  if SIB then
  begin
    P^ := $24;
    Inc(P);
  end;
  case DispBytes of
    1:
      P^ := Byte(RM.Disp);
    4:
      PInteger(P)^ := RM.Disp;
  end;
  Inc(FUsed, Size);
end;

procedure TJitAsmX64.LoadImm(W: TJitWidth; Reg: Integer; Value: Int64);
begin
  if (W <> jw64) or ((Value >= 0) and (Value <= $FFFFFFFF)) then
  begin
    // mov r32, imm32 (zero-extends)
    if Reg >= 8 then
      Emit([$41]);
    Emit([$B8 + (Reg and 7)]);
    D(Cardinal(Value));
  end
  else if (Value < 0) and (Value >= -Int64($80000000)) then
  begin
    // mov r/m64, imm32 (sign-extends)
    ModRM(True, [$C7], 0, False, X64Reg(Reg), False);
    D(Cardinal(Integer(Value)));
  end
  else
  begin
    var Rex: Byte := $48;
    if Reg >= 8 then
      Rex := Rex or 1;
    Emit([Rex, $B8 + (Reg and 7)]);
    Q(UInt64(Value));
  end;
end;

procedure TJitAsmX64.MoveX(W: TJitWidth; const Dst, Src: TX64Op);
begin
  if Dst.Kind = okReg then
    case Src.Kind of
      okReg:
        if W = jw8 then
          ModRM(False, [$0F, $B6], Dst.Reg, False, Src, True)           // movzx r32, r8
        else if (W = jw32) or (Dst.Reg <> Src.Reg) then
          ModRM(W = jw64, [$89], Src.Reg, False, Dst, False);
      okImm:
        LoadImm(W, Dst.Reg, Src.Imm);
      okMem:
        if W = jw8 then
          ModRM(False, [$0F, $B6], Dst.Reg, False, Src, False)          // movzx r32, byte [m]
        else
          ModRM(W = jw64, [$8B], Dst.Reg, False, Src, False);
      okAddr:
        ModRM(True, [$8D], Dst.Reg, False, Src, False);                // lea
    end
  else if (Dst.Kind = okMem) and (Src.Kind = okReg) then
  begin
    if W = jw8 then
      ModRM(False, [$88], Src.Reg, True, Dst, False)
    else
      ModRM(W = jw64, [$89], Src.Reg, False, Dst, False);
  end
  else if (Dst.Kind = okMem) and (Src.Kind = okImm) then
  begin
    if W = jw8 then
    begin
      ModRM(False, [$C6], 0, False, Dst, False);
      Emit([Byte(Src.Imm)]);
    end
    else
    begin
      ModRM(W = jw64, [$C7], 0, False, Dst, False);
      D(Imm32(Src.Imm, W));
    end;
  end
  else
    raise EInvalidOpException.Create('JIT: no such move');
end;

procedure TJitAsmX64.Move(W: TJitWidth; const Dst, Src: TJitOp);
begin
  MoveX(W, X(Dst), X(Src));
end;

procedure TJitAsmX64.LoadIndexedPointer(Dst, Base, Index: TJitReg);
begin
  LoadSIB(jw64, Dst, Base, Index, False, 3);
end;

procedure TJitAsmX64.LoadIndexed(W: TJitWidth; Dst, Base, Index: TJitReg; Sign: Boolean);
begin
  LoadSIB(W, Dst, Base, Index, Sign, 0);
end;

procedure TJitAsmX64.LoadSIB(W: TJitWidth; Dst, Base, Index: TJitReg; Sign: Boolean; Scale: Byte);
begin
  var DstReg := X(JReg(Dst)).Reg;
  var BaseReg := X(JReg(Base)).Reg;
  var IndexReg := X(JReg(Index)).Reg;
  if IndexReg = rSP then
    raise EInvalidOpException.Create('JIT: no such index register');
  var Rex: Byte := $40;
  if Sign or (W = jw64) then
    Rex := Rex or 8;
  if DstReg >= 8 then
    Rex := Rex or 4;
  if IndexReg >= 8 then
    Rex := Rex or 2;
  if BaseReg >= 8 then
    Rex := Rex or 1;
  // mod=00 with base RBP/R13 would mean no base. Use disp8=0 there.
  var Mode: Byte := 0;
  if (BaseReg and 7) = rBP then
    Mode := $40;
  if Rex <> $40 then
    Emit([Rex]);
  if W = jw8 then
  begin
    if Sign then
      Emit([$0F, $BE]) // movsx
    else
      Emit([$0F, $B6]); // movzx
  end
  else if (W = jw32) and Sign then
    Emit([$63]) // movsxd
  else
    Emit([$8B]);
  Emit([Mode or ((DstReg and 7) shl 3) or 4,
    (Scale shl 6) or ((IndexReg and 7) shl 3) or (BaseReg and 7)]);
  if Mode <> 0 then
    Emit([0]);
end;

procedure TJitAsmX64.StoreIndexedWord(Base, Index, Src: TJitReg; Disp: Integer);
begin
  var BaseReg := X(JReg(Base)).Reg;
  var IndexReg := X(JReg(Index)).Reg;
  var SrcReg := X(JReg(Src)).Reg;
  if IndexReg = rSP then
    raise EInvalidOpException.Create('JIT: no such index register');
  var Rex: Byte := $40;
  if SrcReg >= 8 then
    Rex := Rex or 4;
  if IndexReg >= 8 then
    Rex := Rex or 2;
  if BaseReg >= 8 then
    Rex := Rex or 1;
  if Rex <> $40 then
    Emit([Rex]);
  // mov [base + index * 4 + disp32], src32.
  Emit([$89, $80 or ((SrcReg and 7) shl 3) or 4,
    $80 or ((IndexReg and 7) shl 3) or (BaseReg and 7)]);
  D(Cardinal(Disp));
end;

procedure TJitAsmX64.StoreIndexedByte(Base, Index: TJitReg; Disp: Integer; Value: Byte);
begin
  var BaseReg := X(JReg(Base)).Reg;
  var IndexReg := X(JReg(Index)).Reg;
  if IndexReg = rSP then
    raise EInvalidOpException.Create('JIT: no such index register');
  var Rex: Byte := $40;
  if IndexReg >= 8 then
    Rex := Rex or 2;
  if BaseReg >= 8 then
    Rex := Rex or 1;
  if Rex <> $40 then
    Emit([Rex]);
  // mov byte ptr [base + index + disp32], imm8
  Emit([$C6, $84, ((IndexReg and 7) shl 3) or (BaseReg and 7)]);
  D(Cardinal(Disp));
  Emit([Value]);
end;

procedure TJitAsmX64.AluImmediate(W: TJitWidth; const Dst: TX64Op; Extension: Integer; Value: Int64);
begin
  if W = jw8 then
  begin
    ModRM(False, [$80], Extension, False, Dst, True);
    Emit([Byte(Value)]);
    Exit;
  end;
  var Encoded := Imm32(Value, W);
  // The byte operand is extended to the full operand width by the CPU.
  if (Integer(Encoded) >= -128) and (Integer(Encoded) <= 127) then
  begin
    ModRM(W = jw64, [$83], Extension, False, Dst, False);
    Emit([Byte(Encoded)]);
  end
  else
  begin
    ModRM(W = jw64, [$81], Extension, False, Dst, False);
    D(Encoded);
  end;
end;

procedure TJitAsmX64.Alu(Op: TJitAlu; W: TJitWidth; const Dst, Src: TJitOp);
begin
  var A := X(Dst);
  var B := X(Src);
  if B.Kind = okImm then
    AluImmediate(W, A, AluExt[Op], B.Imm)
  else if (B.Kind = okReg) and (A.Kind in [okReg, okMem]) then
    ModRM(W = jw64, [AluToRM[Op] - Ord(W = jw8)], B.Reg, W = jw8, A, W = jw8)
  else if (A.Kind = okReg) and (B.Kind = okMem) then
    ModRM(W = jw64, [AluToRM[Op] + 2 - Ord(W = jw8)], A.Reg, W = jw8, B, False)
  else
    raise EInvalidOpException.Create('JIT: no such operation');
end;

procedure TJitAsmX64.CheckedAddSub32(Op: TJitAlu; const Src: TJitOp; Overflow: TJitLabel);
begin
  Assert(Op in [jaAdd, jaSub]);
  // Both the register and immediate forms set OF for the guest width.
  Alu(Op, jw32, JT0, Src);
  Emit([$0F, $80]); // jo rel32
  var Field := Offset;
  D(0);
  Fix(Field, Overflow);
  SignExtend(jw32, jrT0);
end;

procedure TJitAsmX64.AluDouble(Op: TJitDoubleAlu; const Dst, Src: TJitOp);
const
  Opcode: array[TJitDoubleAlu] of Byte = ($58, $5C, $59, $5E);
begin
  if (Dst.Kind <> okMem) or (Src.Kind <> okMem) then
    raise EInvalidOpException.Create('JIT: double arithmetic requires memory operands');
  // XMM4 is volatile under both x64 ABIs and outside the JIT vector roles.
  Emit([$F2]);
  ModRM(False, [$0F, $10], 4, False, X(Dst), False);
  Emit([$F2]);
  ModRM(False, [$0F, Opcode[Op]], 4, False, X(Src), False);
  Emit([$F2]);
  ModRM(False, [$0F, $11], 4, False, X(Dst), False);
end;

{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
function HostFusedDouble: Boolean;
asm
        .       NOFRAME
        mov     r10, rbx
        mov     eax, 1
        cpuid
        mov     rbx, r10
        AND     ecx, $18001000        // AVX, OSXSAVE, and FMA.
        XOR     eax, eax
        cmp     ecx, $18001000
        jne     @Done
        XOR     ecx, ecx
        xgetbv
        AND     eax, 6                // XMM and YMM state enabled by the host.
        cmp     eax, 6
        sete    al
        movzx   eax, al

@Done:
end;
{$ENDIF}

function TJitAsmX64.HasFusedDouble: Boolean;
begin
  {$IF Defined(CPUX64) and Defined(MSWINDOWS)}
  Result := HostFusedDouble;
  {$ELSEIF Defined(CPUX64) and Defined(LINUX)}
  if not Room(64) then
    Exit(False);
  var Probe := Here;
  // Delphi Linux has no inline assembler. This leaf probe preserves RBX.
  Emit([$53, $B8, 1, 0, 0, 0, $0F, $A2, $5B]); // push rbx; mov eax,1; cpuid; pop rbx
  Emit([$81, $E1, 0, $10, 0, $18, $31, $C0]); // and ecx,$18001000; xor eax,eax
  Emit([$81, $F9, 0, $10, 0, $18]); // cmp ecx,$18001000
  var Missing := EmitJumpIf(jcNe);
  Emit([$31, $C9, $0F, $01, $D0]); // xor ecx,ecx; xgetbv
  Emit([$83, $E0, 6, $83, $F8, 6, $0F, $94, $C0, $0F, $B6, $C0]); // (eax and 6) = 6
  PatchJump(Missing, Offset);
  Emit([$C3]);
  Flush;
  Result := Invoke(Probe, 0, 0, 0, 0) <> 0;
  {$ELSE}
  Result := False;
  {$ENDIF}
end;

procedure TJitAsmX64.FusedDouble(const Dst, A, B, C: TJitOp);
begin
  if (Dst.Kind <> okMem) or (A.Kind <> okMem) or (B.Kind <> okMem) or (C.Kind <> okMem) then
    raise EInvalidOpException.Create('JIT: fused double arithmetic requires memory operands');
  Emit([$F2]);
  ModRM(False, [$0F, $10], 4, False, X(A), False);
  Emit([$F2]);
  ModRM(False, [$0F, $10], 5, False, X(C), False);
  var Addend := X(B);
  var VexMap: Byte := $E2;
  if Addend.Reg >= 8 then
  begin
    VexMap := $C2;
    Addend.Reg := Addend.Reg and 7;
  end;
  // VFMADD213SD xmm4, xmm5, [B]. The VEX prefix carries the base register extension.
  Emit([$C4, VexMap, $D1]);
  ModRM(False, [$A9], 4, False, Addend, False);
  Emit([$F2]);
  ModRM(False, [$0F, $11], 4, False, X(Dst), False);
end;

procedure TJitAsmX64.ByteSwap32(Reg: TJitReg);
begin
  var Physical := FPhys[Reg];
  if Physical >= 8 then
    Emit([$41]);
  Emit([$0F, $C8 + (Physical and 7)]);
end;

procedure TJitAsmX64.SqrtDouble(const Value: TJitOp);
begin
  Emit([$F2]);
  ModRM(False, [$0F, $51], 4, False, X(Value), False);
  Emit([$F2]);
  ModRM(False, [$0F, $11], 4, False, X(Value), False);
end;

procedure TJitAsmX64.RoundDoubleToSingle(const Value: TJitOp);
begin
  if Value.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: floating-point narrowing requires memory');
  Emit([$F2]);
  ModRM(False, [$0F, $5A], 4, False, X(Value), False); // cvtsd2ss xmm4,[value]
  Emit([$F3, $0F, $5A, $E4]); // cvtss2sd xmm4,xmm4
  Emit([$F2]);
  ModRM(False, [$0F, $11], 4, False, X(Value), False);
end;

procedure TJitAsmX64.WidenSwappedSinglePair(const Dest: TJitOp; Value: TJitReg; Special: TJitLabel);
begin
  ByteSwap64(Value);
  Emit([$66]);
  ModRM(True, [$0F, $6E], 4, False, X(JReg(Value)), False); // movq xmm4, value
  ByteSwap64(Value); // Restore the original bits for the signaling-NaN path.
  Emit([$66, $0F, $70, $E4, $01]); // pshufd xmm4, xmm4, 1
  Emit([$66, $0F, $6F, $EC]);      // movdqa xmm5, xmm4
  Emit([$66, $0F, $72, $F5, 1]);   // pslld xmm5, 1
  Emit([$66, $0F, $72, $D5, 24]);  // psrld xmm5, 24
  Move(jw32, JReg(jrT6), JImm($FF));
  Emit([$66]);
  ModRM(False, [$0F, $6E], 0, False, X(JReg(jrT6)), False);
  Emit([$66, $0F, $70, $C0, 0]);   // pshufd xmm0, xmm0, 0
  Emit([$66, $0F, $76, $E8]);      // pcmpeqd xmm5, xmm0
  ModRM(False, [$0F, $50], FPhys[jrT6], False, X64Reg(5), False); // movmskps
  BranchTest(jcNe, jw32, JReg(jrT6), JImm(3), Special);
  Emit([$0F, $5A, $E4]); // cvtps2pd xmm4, xmm4
  ModRM(False, [$0F, $11], 4, False, X(Dest), False); // movups [dest], xmm4
end;

procedure TJitAsmX64.StoreSwappedSinglePair(const Dest, Source: TJitOp);
const
  Conversion: array[0..3, 0..1] of UInt64 = (
    (1023 - 127, 1023 - 127),
    ($000000003FFFFFFF, $000000003FFFFFFF),
    ($C000000000000000, $C000000000000000),
    ($0000000080000000, $0000000080000000));
begin
  // A Gekko paired store takes the sign and fraction bits directly and
  // flushes low exponents to signed zero.
  ModRM(False, [$0F, $10], 4, False, X(Source), False); // movups xmm4,[source]
  Emit([$66, $0F, $6F, $EC]); // movdqa xmm5,xmm4
  Emit([$66, $0F, $73, $F5, 1]); // psllq xmm5,1
  Emit([$66, $0F, $73, $D5, 53]); // psrlq xmm5,53
  Move(jw64, JReg(jrT6), JImm(NativeInt(@Conversion)));
  ModRM(False, [$0F, $10], 0, False, X(JMem(jrT6, 0)), False);
  Emit([$66, $0F, $66, $E8]); // pcmpgtd xmm5,xmm0
  Emit([$66, $0F, $70, $ED, $A0]); // pshufd xmm5,xmm5,$a0
  Emit([$66, $0F, $6F, $CC]); // movdqa xmm1,xmm4
  Emit([$66, $0F, $73, $D4, 29]); // psrlq xmm4,29
  ModRM(False, [$0F, $10], 0, False, X(JMem(jrT6, 16)), False);
  Emit([$66, $0F, $DB, $E0]); // pand xmm4,xmm0
  ModRM(False, [$0F, $10], 0, False, X(JMem(jrT6, 32)), False);
  Emit([$66, $0F, $DB, $C1]); // pand xmm0,xmm1
  Emit([$66, $0F, $73, $D0, 32]); // psrlq xmm0,32
  Emit([$66, $0F, $EB, $E0]); // por xmm4,xmm0
  Emit([$66, $0F, $73, $D1, 32]); // psrlq xmm1,32
  ModRM(False, [$0F, $10], 0, False, X(JMem(jrT6, 48)), False);
  Emit([$66, $0F, $DB, $C8]); // pand xmm1,xmm0
  Emit([$66, $0F, $DB, $E5]); // pand xmm4,xmm5
  Emit([$66, $0F, $DF, $E9]); // pandn xmm5,xmm1
  Emit([$66, $0F, $EB, $E5]); // por xmm4,xmm5
  Emit([$66, $0F, $70, $E4, $02]); // pshufd xmm4,xmm4,2
  Emit([$66]);
  ModRM(True, [$0F, $7E], 4, False, X(JReg(jrT0)), False);
  ByteSwap64(jrT0);
  Move(jw64, Dest, JReg(jrT0));
end;

procedure TJitAsmX64.FusedSinglePair(const Dest, A, B, C: TJitOp; Broadcast, Subtract, Negate: Boolean; Slow: TJitLabel);
const
  Limits: array[0..7, 0..1] of UInt64 = (
    ($7FFFFFFFFFFFFFFF, $7FFFFFFFFFFFFFFF), // magnitude mask
    ($3810000000000000, $3810000000000000), // minimum normal single
    ($47F0000000000000, $47F0000000000000), // 2^128
    ($0000000008000000, $0000000008000000), // rounding to 25 significant bits
    ($FFFFFFFFF0000000, $FFFFFFFFF0000000),
    ($000000001FFFFFFF, $000000001FFFFFFF), // double-rounding check
    ($0000000010000000, $0000000010000000),
    ($8000000000000000, $8000000000000000));

  procedure LoadLimit(RegisterIndex, LimitIndex: Integer);
  begin
    ModRM(False, [$0F, $10], RegisterIndex, False, X(JMem(jrT2, 16 * LimitIndex)), False);
  end;

  procedure CheckMask(RegisterIndex: Integer);
  begin
    Emit([$66]);
    ModRM(False, [$0F, $50], FPhys[jrT0], False, X64Reg(RegisterIndex), False);
    BranchTest(jcNe, jw32, JReg(jrT0), JImm(3), Slow);
  end;

  procedure CheckRange(RegisterIndex: Integer; CheckUpper: Boolean);
  begin
    LoadLimit(0, 0);
    Emit([$66]);
    ModRM(False, [$0F, $54], 0, False, X64Reg(RegisterIndex), False); // andpd xmm0,xmmN
    Emit([$66, $0F, $57, $C9]); // xorpd xmm1,xmm1
    Emit([$66, $0F, $C2, $C8, 4]); // cmpneqpd xmm1,xmm0
    LoadLimit(2, 1);
    Emit([$66, $0F, $C2, $D0, 6]); // cmpnlepd xmm2,xmm0 (unordered or minimum > magnitude)
    Emit([$66, $0F, $54, $D1]); // andpd xmm2,xmm1 (allow zero)
    if CheckUpper then
    begin
      LoadLimit(1, 2);
      Emit([$66, $0F, $C2, $C1, 5]); // cmpnltpd xmm0,xmm1 (unordered or magnitude >= 2^128)
      Emit([$66, $0F, $56, $D0]); // orpd xmm2,xmm0
    end;
    CheckMask(2);
  end;

begin
  Move(jw64, JReg(jrT2), JImm(NativeInt(@Limits)));
  ModRM(False, [$0F, $10], 3, False, X(A), False);
  ModRM(False, [$0F, $10], 4, False, X(B), False);
  if Broadcast then
  begin
    Emit([$F2]);
    ModRM(False, [$0F, $12], 5, False, X(C), False); // movddup xmm5,[C]
  end
  else
    ModRM(False, [$0F, $10], 5, False, X(C), False);
  // Restrict the inputs to normal singles by magnitude (or signed zero).
  // Double arithmetic stays in range, including the multiplier's extra bit.
  CheckRange(3, True);
  CheckRange(4, True);
  CheckRange(5, True);
  LoadLimit(0, 3);
  Emit([$66, $0F, $D4, $E8]); // paddq xmm5,xmm0
  LoadLimit(0, 4);
  Emit([$66, $0F, $DB, $E8]); // pand xmm5,xmm0
  if Subtract then
  begin
    LoadLimit(0, 7);
    Emit([$66, $0F, $57, $E0]); // xorpd xmm4,xmm0
  end;
  Emit([$C4, $E2, $D1, $A8, $DC]); // vfmadd213pd xmm3,xmm5,xmm4
  // Guest underflow and binary64 results on a binary32 midpoint need the
  // exact path, which also handles non-nearest guest rounding modes.
  CheckRange(3, False);
  LoadLimit(0, 5);
  Emit([$66, $0F, $DB, $C3]); // pand xmm0,xmm3
  LoadLimit(1, 6);
  Emit([$66, $0F, $76, $C1]); // pcmpeqd xmm0,xmm1
  Emit([$66, $0F, $70, $C0, $A0]); // pshufd xmm0,xmm0,$a0
  CheckMask(0);
  Emit([$66, $0F, $5A, $DB]); // cvtpd2ps xmm3,xmm3
  Emit([$0F, $5A, $DB]); // cvtps2pd xmm3,xmm3
  if Negate then
  begin
    LoadLimit(0, 7);
    Emit([$66, $0F, $57, $D8]); // xorpd xmm3,xmm0
  end;
  ModRM(False, [$0F, $11], 3, False, X(Dest), False);
end;

procedure TJitAsmX64.WidenSingleToDouble(const Value: TJitOp);
begin
  if Value.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: floating-point widening requires memory');
  Emit([$F3]);
  ModRM(False, [$0F, $5A], 4, False, X(Value), False); // cvtss2sd xmm4,[value]
  Emit([$F2]);
  ModRM(False, [$0F, $11], 4, False, X(Value), False);
end;

procedure TJitAsmX64.Signed32ToDouble(const Dest: TJitOp; Src: TJitReg);
begin
  Emit([$F2]);
  ModRM(False, [$0F, $2A], 4, False, X(JReg(Src)), False); // cvtsi2sd xmm4,r32
  Emit([$F2]);
  ModRM(False, [$0F, $11], 4, False, X(Dest), False);
end;

procedure TJitAsmX64.DoubleToInt32(Dest: TJitReg; const Src: TJitOp; Nearest: Boolean);
begin
  Emit([$F2]);
  ModRM(False, [$0F, Byte($2C + Ord(Nearest))], FPhys[Dest], False, X(Src), False);
end;

procedure TJitAsmX64.LoadLow16(Dst: TJitReg; const Src: TJitOp);
begin
  if Src.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: low word load requires a memory operand');
  var R := X(JReg(Dst));
  ModRM(False, [$0F, $B7], R.Reg, False, X(Src), False); // movzx r32, m16
end;

procedure TJitAsmX64.LoadSigned16(Dst: TJitReg; const Src: TJitOp);
begin
  ModRM(False, [$0F, $BF], FPhys[Dst], False, X(Src), False); // movsx r32, m16
end;

procedure TJitAsmX64.StoreNative16(const Dest: TJitOp; Src: TJitReg);
begin
  Emit([$66]);
  ModRM(False, [$89], FPhys[Src], False, X(Dest), False);
end;

procedure TJitAsmX64.ByteSwap64(Reg: TJitReg);
begin
  var Physical := FPhys[Reg];
  Emit([Byte($48 or (Physical shr 3)), $0F, Byte($C8 + (Physical and 7))]);
end;

procedure TJitAsmX64.LoadBE16(Dst: TJitReg; const Src: TJitOp; Signed: Boolean);
begin
  if Src.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: big-endian word load requires a memory operand');
  var R := X(JReg(Dst));
  ModRM(False, [$0F, $B7], R.Reg, False, X(Src), False);  // movzx r32, m16
  ByteSwap32(Dst);
  if Signed then
    Shift(jsSar, jw32, Dst, 16)
  else
    Shift(jsShr, jw32, Dst, 16);
end;

procedure TJitAsmX64.Multiply32(Dst, Src: TJitReg);
begin
  ModRM(False, [$0F, $AF], FPhys[Dst], False, X(JReg(Src)), False);
end;

procedure TJitAsmX64.Multiply64(Dst, Src: TJitReg);
begin
  ModRM(True, [$0F, $AF], FPhys[Dst], False, X(JReg(Src)), False);
end;

procedure TJitAsmX64.Divide32(Signed: Boolean);
begin
  if Signed then
    Emit([$99, $F7, $F9]) // cdq; idiv ecx
  else
    Emit([$31, $D2, $F7, $F1]); // xor edx,edx; div ecx
end;

procedure TJitAsmX64.DivideUnsigned64;
begin
  Emit([$31, $D2, $48, $F7, $F1]); // xor edx,edx; div rcx
end;

procedure TJitAsmX64.CountLeadingZeros32(Reg: TJitReg);
begin
  var Arg := JReg(Reg);
  var Done := NewLabel;
  var Zero := NewLabel;
  Branch(jcEq, jw32, Arg, JImm(0), Zero);
  ModRM(False, [$0F, $BD], FPhys[Reg], False, X(Arg), False); // bsr
  Alu(jaXor, jw32, Arg, JImm(31));
  Jump(Done);
  Bind(Zero);
  Move(jw32, Arg, JImm(32));
  Bind(Done);
end;

procedure TJitAsmX64.Shift32ByT1(Op: TJitShift; Dst: TJitReg);
const
  Ext: array[TJitShift] of Integer = (4, 5, 7);
begin
  ModRM(False, [$D3], Ext[Op], False, X(JReg(Dst)), False);
end;

procedure TJitAsmX64.StoreFixed32(const Dst: TJitOp; Src: TJitReg; Fraction: Integer);
begin
  // Both XMM4 and XMM5 are volatile and outside the vector roles.
  Emit([$F3]);
  ModRM(False, [$0F, $2A], 4, False, X(JReg(Src)), False);
  if Fraction <> 0 then
  begin
    LoadImm(jw32, FPhys[Src], (127 - Fraction) shl 23);
    Emit([$66]);
    ModRM(False, [$0F, $6E], 5, False, X(JReg(Src)), False);
    Emit([$F3, $0F, $59, $E5]); // mulss xmm4, xmm5
  end;
  Emit([$F3]);
  ModRM(False, [$0F, $11], 4, False, X(Dst), False);
end;

procedure TJitAsmX64.Shift(Op: TJitShift; W: TJitWidth; Dst: TJitReg; Count: Integer);
const
  Ext: array[TJitShift] of Integer = (4, 5, 7);
begin
  // shl/shr/sar r, imm8 (C1 /4, /5, /7)
  ModRM(W = jw64, [$C1], Ext[Op], False, X(JReg(Dst)), False);
  Emit([Byte(Count)]);
end;

procedure TJitAsmX64.ShiftVariable(Op: TJitShift; W: TJitWidth; Dst: TJitReg);
const
  Ext: array[TJitShift] of Integer = (4, 5, 7);
begin
  // Both x64 conventions place T1 in RCX.
  ModRM(W = jw64, [$D3], Ext[Op], False, X(JReg(Dst)), False);
end;

procedure TJitAsmX64.SignExtend(W: TJitWidth; Dst: TJitReg);
begin
  // movsxd r64, r32 (63); movsx r64, r8 (0F BE); nothing for 64 bits
  var R := X(JReg(Dst));
  case W of
    jw8:
      ModRM(True, [$0F, $BE], R.Reg, False, R, True);
    jw32:
      ModRM(True, [$63], R.Reg, False, R, False);
  end;
end;

procedure TJitAsmX64.EmitCompare(W: TJitWidth; const A, B: TJitOp);
begin
  // cmp (81 /7 or 80 /7 with a constant; 39 cmp r/m, r; 3B cmp r, r/m)
  var P := X(A);
  var R := X(B);
  if R.Kind = okImm then
    AluImmediate(W, P, 7, R.Imm)
  else if (R.Kind = okReg) and (P.Kind in [okReg, okMem]) then
    ModRM(W = jw64, [$39 - Ord(W = jw8)], R.Reg, W = jw8, P, W = jw8)
  else if (P.Kind = okReg) and (R.Kind = okMem) then
    ModRM(W = jw64, [$3B - Ord(W = jw8)], P.Reg, W = jw8, R, False)
  else
    raise EInvalidOpException.Create('JIT: no such comparison');
end;

procedure TJitAsmX64.EmitTest(W: TJitWidth; const A, B: TJitOp);
begin
  // test (A8 test al, imm8; F6 /0, F7 /0 with a constant; 84, 85 test r/m, r)
  var P := X(A);
  var R := X(B);
  if R.Kind = okImm then
  begin
    if W = jw8 then
    begin
      if (P.Kind = okReg) and (P.Reg = rAX) then
        Emit([$A8])
      else
        ModRM(False, [$F6], 0, False, P, True);
      Emit([Byte(R.Imm)]);
    end
    else
    begin
      ModRM(W = jw64, [$F7], 0, False, P, False);
      D(Imm32(R.Imm, W));
    end;
  end
  else if (R.Kind = okReg) and (P.Kind in [okReg, okMem]) then
    ModRM(W = jw64, [$85 - Ord(W = jw8)], R.Reg, W = jw8, P, W = jw8)
  else
    raise EInvalidOpException.Create('JIT: no such test');
end;

function TJitAsmX64.EmitJumpIf(Cond: TJitCond): NativeInt;
begin
  Emit([$0F, $80 or CondCode[Cond]]);                    // jcc rel32
  Result := Offset;
  D(0);
end;

function TJitAsmX64.EmitJump: NativeInt;
begin
  Emit([$E9]);                                           // jmp rel32
  Result := Offset;
  D(0);
end;

procedure TJitAsmX64.PatchJump(Field, Target: NativeInt);
begin
  PInteger(Base + Field)^ := Integer(Target - (Field + 4));
end;

function TJitAsmX64.JumpTargetOf(Field: NativeInt): NativeInt;
begin
  Result := Field + 4 + PInteger(Base + Field)^;
end;

procedure TJitAsmX64.MoveArgs(const Args: array of TJitOp);
var
  Src: array[0..3] of TX64Op;
  Pending: array[0..3] of Boolean;
begin
  // The arguments into their registers, each once no other still to be
  // moved reads its register (arguments that read each other's raise).
  if Length(Args) > Length(FArgs) then
    raise EInvalidOpException.Create('JIT: too many arguments');
  var Left := 0;
  for var K := 0 to High(Args) do
  begin
    Src[K] := X(Args[K]);
    Pending[K] := not ((Src[K].Kind = okReg) and (Src[K].Reg = FArgs[K]));
    if Pending[K] then
      Inc(Left);
  end;
  while Left > 0 do
  begin
    var Moved := False;
    for var K := 0 to High(Args) do
      if Pending[K] then
      begin
        var Blocked := False;
        for var M := 0 to High(Args) do
          if (M <> K) and Pending[M] and (Src[M].Kind <> okImm) and (Src[M].Reg = FArgs[K]) then
            Blocked := True;
        if not Blocked then
        begin
          MoveX(jw64, X64Reg(FArgs[K]), Src[K]);
          Pending[K] := False;
          Dec(Left);
          Moved := True;
        end;
      end;
    if not Moved then
      raise EInvalidOpException.Create('JIT: call arguments read each other');
  end;
end;

procedure TJitAsmX64.Call(Routine: Pointer; const Args: array of TJitOp);
begin
  MoveArgs(Args);
  LoadImm(jw64, rAX, Int64(NativeUInt(Routine)));
  Emit([$FF, $D0]);                                      // call rax
end;

procedure TJitAsmX64.CallAt(const Routine: TJitOp; const Args: array of TJitOp);
begin
  if Routine.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: no such call');
  MoveArgs(Args);
  ModRM(False, [$FF], 2, False, X(Routine), False);      // call r/m64
end;

procedure TJitAsmX64.JumpIndirect(const Target: TJitOp);
begin
  ModRM(False, [$FF], 4, False, X(Target), False);       // jmp r/m64
end;

procedure TJitAsmX64.EnterJump;
begin
  Enter;
  if FArgs[3] <> FPhys[jrT1] then
    MoveX(jw64, X64Reg(FPhys[jrT1]), X64Reg(FArgs[3]));
  ModRM(False, [$FF], 4, False, X64Reg(FArgs[2]), False);
end;

{ ARM64 }

const
  // AArch64 registers x0..x30; 31 is SP or the zero register by instruction.
  // x16, x17 and x8 are the backend's own: an address or a call's target, a
  // value, a second operand. x25 is Self + 32 KB, for fields past 32 KB;
  // x27, x28 the windows asked for (AddWindow).
  aIP0 = 16;
  aIP1 = 17;
  aTmp = 8;
  aHigh = 25;
  aZR = 31;
  A64High = 32768;
  A64WinReg: array[0..1] of Integer = (27, 28);
  // TJitCond as AArch64 condition codes (the opposite: bit 0 flipped).
  A64Cond: array[TJitCond] of Cardinal = (0, 1, 11, 13, 12, 10, 3, 9, 8, 2);
  // TJitAlu: ADD, SUB, AND, ORR, EOR (shifted register, 32-bit; bit 31 for
  // 64), and AND, ORR, EOR with a bitmask constant.
  A64AluReg: array[TJitAlu] of Cardinal = ($0B000000, $4B000000, $0A000000, $2A000000, $4A000000);
  A64AluImm: array[TJitAlu] of Cardinal = (0, 0, $12000000, $32000000, $52000000);
  A64Bytes: array[TJitWidth] of Integer = (1, 4, 8);

type
  // TJitAsm's operations as AArch64 instructions with the AAPCS64
  // convention: arguments in x0..x3, the result in x0, x19..x28 kept by a
  // callee (Self x19, Ctx x20, S0..S3 x21..x24, S4 x26), x18 left alone (the
  // platform's); the scratch roles T0 in x0 (a call's result is there),
  // T1..T6 in x9..x14. Enter's frame: x29, x30, x19..x28 in 96 bytes below
  // the caller's SP. Calls are BL where the routine is within reach (128 MB).
  // The memory, the instruction cache and the unwind data are a subclass's.
  TJitAsmA64 = class abstract(TJitAsm)
  private
    // The windows: Self + FWinBase[K] in A64WinReg[K].
    FLeaf: Boolean;
    FWinBase: array[0..1] of Integer;
    FWins: Integer;
  protected
    FPhys: array[TJitReg] of Byte;
    function HasS4: Boolean; override;
    procedure I(V: Cardinal); inline;
    procedure LoadImm(Is64: Boolean; Rd: Integer; Value: UInt64);
    procedure MovReg(Is64: Boolean; Rd, RM: Integer);
    procedure AddImm(Is64: Boolean; Rd, Rn: Integer; Value: Int64);
    function Direct(var Base, Disp: Integer; Size: Integer): Boolean;
    procedure LoadStore(Store: Boolean; Size, Rt, Base, Disp: Integer);
    function Fetch(W: TJitWidth; const Op: TJitOp; Scratch: Integer): Integer;
    procedure AluReg(Op: TJitAlu; W: TJitWidth; Rd: Integer; const Src: TJitOp);
    procedure MoveArgs(const Args: array of TJitOp);
    procedure EmitCompare(W: TJitWidth; const A, B: TJitOp); override;
    procedure EmitTest(W: TJitWidth; const A, B: TJitOp); override;
    function EmitJumpIf(Cond: TJitCond): NativeInt; override;
    function EmitJump: NativeInt; override;
    procedure EmitJumpIfTo(Cond: TJitCond; Target: NativeInt); override;
    function EmitTestJump(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp): NativeInt; override;
    procedure PatchJump(Field, Target: NativeInt); override;
    function JumpTargetOf(Field: NativeInt): NativeInt; override;
  public
    constructor Create(Size: NativeInt; Leaf: Boolean = False);
    procedure Move(W: TJitWidth; const Dst, Src: TJitOp); override;
    procedure LoadIndexedPointer(Dst, Base, Index: TJitReg); override;
    procedure StoreIndexedWord(Base, Index, Src: TJitReg; Disp: Integer); override;
    procedure Alu(Op: TJitAlu; W: TJitWidth; const Dst, Src: TJitOp); override;
    procedure AluDouble(Op: TJitDoubleAlu; const Dst, Src: TJitOp); override;
    function HasNormalSingle: Boolean; override;
    procedure NormalSingle(Op: TJitDoubleAlu; Slow: TJitLabel); override;
    procedure CompareSingle(Greater: Boolean; Slow: TJitLabel); override;
    procedure AccumulateSingle(Slow: TJitLabel); override;
    procedure ConvertSingle32(ToSingle: Boolean; Slow: TJitLabel); override;
    function HasFusedDouble: Boolean; override;
    procedure FusedDouble(const Dst, A, B, C: TJitOp); override;
    procedure SqrtDouble(const Value: TJitOp); override;
    procedure RoundDoubleToSingle(const Value: TJitOp); override;
    procedure WidenSingleToDouble(const Value: TJitOp); override;
    procedure Signed32ToDouble(const Dest: TJitOp; Src: TJitReg); override;
    procedure DoubleToInt32(Dest: TJitReg; const Src: TJitOp; Nearest: Boolean = False); override;
    procedure LoadSigned16(Dst: TJitReg; const Src: TJitOp); override;
    procedure StoreNative16(const Dest: TJitOp; Src: TJitReg); override;
    procedure ByteSwap32(Reg: TJitReg); override;
    procedure ByteSwap64(Reg: TJitReg); override;
    procedure LoadBE16(Dst: TJitReg; const Src: TJitOp; Signed: Boolean); override;
    procedure Multiply32(Dst, Src: TJitReg); override;
    procedure Multiply64(Dst, Src: TJitReg); override;
    procedure Divide32(Signed: Boolean); override;
    procedure DivideUnsigned64; override;
    procedure CountLeadingZeros32(Reg: TJitReg); override;
    procedure Shift32ByT1(Op: TJitShift; Dst: TJitReg); override;
    procedure StoreFixed32(const Dst: TJitOp; Src: TJitReg; Fraction: Integer); override;
    procedure Shift(Op: TJitShift; W: TJitWidth; Dst: TJitReg; Count: Integer); override;
    procedure ShiftVariable(Op: TJitShift; W: TJitWidth; Dst: TJitReg); override;
    procedure SignExtend(W: TJitWidth; Dst: TJitReg); override;
    procedure Call(Routine: Pointer; const Args: array of TJitOp); override;
    procedure CallAt(const Routine: TJitOp; const Args: array of TJitOp); override;
    procedure JumpIndirect(const Target: TJitOp); override;
    procedure AddWindow(Disp: Integer); override;
    procedure Enter; override;
    procedure Leave(const Value: TJitOp); override;
    procedure EnterJump; override;
  end;

function A64LogicalImm(Value: UInt64; Is64: Boolean; out Bits: Cardinal): Boolean;

  function IsMask(V: UInt64): Boolean;
  begin
    Result := (V <> 0) and (((V + 1) and V) = 0);
  end;

  function IsShiftedMask(V: UInt64): Boolean;
  begin
    Result := (V <> 0) and IsMask((V - 1) or V);
  end;

  function TrailingZeros(V: UInt64): Cardinal;
  begin
    Result := 0;
    while (Result < 64) and ((V and (UInt64(1) shl Result)) = 0) do
      Inc(Result);
  end;

  function TrailingOnes(V: UInt64): Cardinal;
  begin
    Result := TrailingZeros(not V);
  end;

  function LeadingOnes(V: UInt64): Cardinal;
  begin
    Result := 0;
    while (Result < 64) and ((V and (UInt64(1) shl (63 - Result))) <> 0) do
      Inc(Result);
  end;

begin
  // A logical instruction's bitmask constant (N:immr:imms in bits 22..10),
  // as LLVM's processLogicalImmediate finds it: a run of ones, rotated,
  // repeated in elements of 2..64 bits.
  Result := False;
  Bits := 0;
  var RegSize: Cardinal := 32;
  if Is64 then
    RegSize := 64;
  if (Value = 0) or (Value = not UInt64(0)) then
    Exit;
  if not Is64 and (((Value shr 32) <> 0) or (Value = $FFFFFFFF)) then
    Exit;
  var Size := RegSize;
  repeat
    Size := Size div 2;
    var M := (UInt64(1) shl Size) - 1;
    if (Value and M) <> ((Value shr Size) and M) then
    begin
      Size := Size * 2;
      Break;
    end;
  until Size <= 2;
  var Mask := not UInt64(0) shr (64 - Size);
  var V := Value and Mask;
  var Rot, Ones: Cardinal;
  if IsShiftedMask(V) then
  begin
    Rot := TrailingZeros(V);
    Ones := TrailingOnes(V shr Rot);
  end
  else
  begin
    V := V or not Mask;
    if not IsShiftedMask(not V) then
      Exit;
    var Lead := LeadingOnes(V);
    Rot := 64 - Lead;
    Ones := Lead + TrailingOnes(V) - (64 - Size);
  end;
  var Immr := (Size - Rot) and (Size - 1);
  var NImms := (not UInt64(Size - 1) shl 1) or (Ones - 1);
  var N := ((NImms shr 6) and 1) xor 1;
  Bits := (Cardinal(N) shl 22) or (Immr shl 16) or (Cardinal(NImms and $3F) shl 10);
  Result := True;
end;

constructor TJitAsmA64.Create(Size: NativeInt; Leaf: Boolean);
const
  Phys: array[TJitReg] of Byte = (19, 20, 21, 22, 23, 24, 0, 9, 10, 11, 12, 13, 14, 26);
  LeafPhys: array[TJitReg] of Byte = (1, 2, 3, 4, 5, 6, 0, 9, 10, 11, 12, 13, 14, 7);
begin
  FLeaf := Leaf;
  for var R := Low(TJitReg) to High(TJitReg) do
    if FLeaf then
      FPhys[R] := LeafPhys[R]
    else
      FPhys[R] := Phys[R];
  inherited Create(Size);
end;

procedure TJitAsmA64.I(V: Cardinal);
begin
  D(V);
end;

procedure TJitAsmA64.LoadImm(Is64: Boolean; Rd: Integer; Value: UInt64);
begin
  // MOVZ (MOVN when more of its 16-bit pieces are all ones than all zeros),
  // then MOVK for each other piece; 32 bits zero-extend. (Not LDR from a
  // pool after the code: those loads miss the data cache.)
  var Pieces := 2;
  if Is64 then
    Pieces := 4
  else
    Value := Value and $FFFFFFFF;
  var Zeros := 0;
  var Ones := 0;
  for var K := 0 to Pieces - 1 do
    case (Value shr (16 * K)) and $FFFF of
      0:
        Inc(Zeros);
      $FFFF:
        Inc(Ones);
    end;
  var Inverted := Ones > Zeros;
  var Needed := Pieces - Zeros;
  if Inverted then
    Needed := Pieces - Ones;
  var Sf := Cardinal(Ord(Is64)) shl 31;
  var Skip: Cardinal := 0;
  if Inverted then
    Skip := $FFFF;
  var First := True;
  for var K := 0 to Pieces - 1 do
  begin
    var C := Cardinal((Value shr (16 * K)) and $FFFF);
    if (C = Skip) and ((K > 0) or (Needed > 0)) then
      Continue;
    if not First then
      I(Sf or $72800000 or (Cardinal(K) shl 21) or (C shl 5) or Cardinal(Rd))                  // movk
    else if Inverted then
      I(Sf or $12800000 or (Cardinal(K) shl 21) or ((not C and $FFFF) shl 5) or Cardinal(Rd))  // movn
    else
      I(Sf or $52800000 or (Cardinal(K) shl 21) or (C shl 5) or Cardinal(Rd));                 // movz
    First := False;
  end;
end;

procedure TJitAsmA64.MovReg(Is64: Boolean; Rd, Rm: Integer);
begin
  // orr Rd, zr, Rm (32 bits zero-extend)
  I((Cardinal(Ord(Is64)) shl 31) or $2A0003E0 or (Cardinal(Rm) shl 16) or Cardinal(Rd));
end;

procedure TJitAsmA64.AddImm(Is64: Boolean; Rd, Rn: Integer; Value: Int64);
begin
  // Rd := Rn + Value: add or sub with a 12-bit constant (shifted by 12 or
  // not), else through x8.
  var Sf := Cardinal(Ord(Is64)) shl 31;
  var Op: Cardinal := $11000000;
  var V := Value;
  if V < 0 then
  begin
    Op := $51000000;
    V := -V;
  end;
  if V < 4096 then
    I(Sf or Op or (Cardinal(V) shl 10) or (Cardinal(Rn) shl 5) or Cardinal(Rd))
  else if ((V and $FFF) = 0) and (V < 4096 * 4096) then
    I(Sf or Op or (1 shl 22) or (Cardinal(V shr 12) shl 10) or (Cardinal(Rn) shl 5) or Cardinal(Rd))
  else
  begin
    LoadImm(Is64, aTmp, UInt64(Value));
    I(Sf or $0B000000 or (aTmp shl 16) or (Cardinal(Rn) shl 5) or Cardinal(Rd));                // add (register)
  end;
end;

function TJitAsmA64.Direct(var Base, Disp: Integer; Size: Integer): Boolean;
begin
  // Whether [Base + Disp] is one load or store: a scaled 12-bit offset (from
  // Self + 32 KB past 32 KB), an unscaled 9-bit one.
  if (Disp >= 0) and (Disp mod Size = 0) and (Disp div Size < 4096) then
    Exit(True);
  if not FLeaf and (Base = FPhys[jrSelf]) and (Disp >= A64High) and ((Disp - A64High) mod Size = 0) and
    ((Disp - A64High) div Size < 4096) then
  begin
    Base := aHigh;
    Dec(Disp, A64High);
    Exit(True);
  end;
  if not FLeaf and (Base = FPhys[jrSelf]) then
    for var K := 0 to FWins - 1 do
      if (Disp >= FWinBase[K]) and ((Disp - FWinBase[K]) mod Size = 0) and ((Disp - FWinBase[K]) div Size < 4096) then
      begin
        Base := A64WinReg[K];
        Dec(Disp, FWinBase[K]);
        Exit(True);
      end;
  Result := (Disp >= -256) and (Disp < 256);
end;

function TJitAsmA64.HasS4: Boolean;
begin
  Result := True;
end;

procedure TJitAsmA64.AddWindow(Disp: Integer);
begin
  if FLeaf then
    Exit;
  // Self + Disp (rounded down to 4 KB) in the next window register, unless
  // a window reaches it already (8-byte fields: 32 KB from its base).
  if (Disp < 0) or (Disp >= 4096 * 4096) then
    Exit;
  if (Disp >= A64High) and (Disp - A64High < 32768) then
    Exit;
  for var K := 0 to FWins - 1 do
    if (Disp >= FWinBase[K]) and (Disp - FWinBase[K] < 32768) then
      Exit;
  if FWins < Length(FWinBase) then
  begin
    FWinBase[FWins] := Disp and not $FFF;
    Inc(FWins);
  end;
end;

procedure TJitAsmA64.LoadStore(Store: Boolean; Size, Rt, Base, Disp: Integer);
begin
  // ldrb/strb, ldr/str w or x at [Base + Disp]: one instruction where
  // Direct, else Disp in x16 as an index. Loads zero-extend.
  var SizeBits: Cardinal := 3;
  case Size of
    1:
      SizeBits := 0;
    2:
      SizeBits := 1;
    4:
      SizeBits := 2;
  end;
  var B := Base;
  var Dsp := Disp;
  var One := Direct(B, Dsp, Size);
  var Common := (SizeBits shl 30) or (Cardinal(Ord(not Store)) shl 22) or (Cardinal(B) shl 5) or Cardinal(Rt);
  if One and (Dsp >= 0) and (Dsp mod Size = 0) and (Dsp div Size < 4096) then
    I(Common or $39000000 or (Cardinal(Dsp div Size) shl 10))
  else if One then
    I(Common or $38000000 or ((Cardinal(Dsp) and $1FF) shl 12))
  else
  begin
    LoadImm(True, aIP0, UInt64(Int64(Disp)));
    I(Common or $38206800 or (aIP0 shl 16));
  end;
end;

function TJitAsmA64.Fetch(W: TJitWidth; const Op: TJitOp; Scratch: Integer): Integer;
begin
  // The operand's value in a register: its own, or Scratch with a constant
  // (W bits), memory (W bits, zero-extended) or an address.
  Result := Scratch;
  case Op.Kind of
    okReg:
      Result := FPhys[Op.Reg];
    okImm:
      LoadImm(W = jw64, Scratch, UInt64(Op.Imm));
    okMem:
      LoadStore(False, A64Bytes[W], Scratch, FPhys[Op.Reg], Op.Disp);
    okAddr:
      AddImm(True, Scratch, FPhys[Op.Reg], Op.Disp);
  end;
end;

procedure TJitAsmA64.Move(W: TJitWidth; const Dst, Src: TJitOp);
begin
  if Dst.Kind = okReg then
  begin
    var R := FPhys[Dst.Reg];
    case Src.Kind of
      okReg:
        case W of
          jw8:
            I($53001C00 or (Cardinal(FPhys[Src.Reg]) shl 5) or Cardinal(R));                     // uxtb
            jw32:
            MovReg(False, R, FPhys[Src.Reg]);
          jw64:
            if R <> FPhys[Src.Reg] then
              MovReg(True, R, FPhys[Src.Reg]);
        end;
      okImm:
        // (As x64's: a constant for 8 or 32 bits fills 32.)
        LoadImm(W = jw64, R, UInt64(Src.Imm));
      okMem:
        LoadStore(False, A64Bytes[W], R, FPhys[Src.Reg], Src.Disp);
      okAddr:
        AddImm(True, R, FPhys[Src.Reg], Src.Disp);
    end;
  end
  else if (Dst.Kind = okMem) and (Src.Kind in [okReg, okImm]) then
  begin
    var S := aZR;
    if (Src.Kind = okReg) or (Src.Imm <> 0) then
      S := Fetch(W, Src, aIP1);
    LoadStore(True, A64Bytes[W], S, FPhys[Dst.Reg], Dst.Disp);
  end
  else
    raise EInvalidOpException.Create('JIT: no such move');
end;

procedure TJitAsmA64.AluReg(Op: TJitAlu; W: TJitWidth; Rd: Integer; const Src: TJitOp);
begin
  // Rd := Rd op Src, 64 bits or 32 (zero-extended).
  var Sf := Cardinal(Ord(W = jw64)) shl 31;
  if Src.Kind = okImm then
  begin
    if Op in [jaAdd, jaSub] then
    begin
      var V := Src.Imm;
      if Op = jaSub then
        V := -V;
      AddImm(W = jw64, Rd, Rd, V);
      Exit;
    end;
    var V := UInt64(Src.Imm);
    if W <> jw64 then
      V := V and $FFFFFFFF;
    var Bits: Cardinal;
    if A64LogicalImm(V, W = jw64, Bits) then
    begin
      I(Sf or A64AluImm[Op] or Bits or (Cardinal(Rd) shl 5) or Cardinal(Rd));
      Exit;
    end;
  end;
  var S := Fetch(W, Src, aTmp);
  I(Sf or A64AluReg[Op] or (Cardinal(S) shl 16) or (Cardinal(Rd) shl 5) or Cardinal(Rd));
end;

procedure TJitAsmA64.LoadIndexedPointer(Dst, Base, Index: TJitReg);
begin
  // LDR Xt, [Xn, Xm, LSL #3].
  I($F8607800 or (Cardinal(FPhys[Index]) shl 16) or (Cardinal(FPhys[Base]) shl 5) or FPhys[Dst]);
end;

procedure TJitAsmA64.StoreIndexedWord(Base, Index, Src: TJitReg; Disp: Integer);
begin
  // ADD X17, Xn, Xm, LSL #2. LoadStore may use X16 for a large offset.
  I($8B000800 or (Cardinal(FPhys[Index]) shl 16) or (Cardinal(FPhys[Base]) shl 5) or aIP1);
  LoadStore(True, 4, FPhys[Src], aIP1, Disp);
end;

procedure TJitAsmA64.Alu(Op: TJitAlu; W: TJitWidth; const Dst, Src: TJitOp);
begin
  if (Dst.Kind = okReg) and (W <> jw8) and (Src.Kind <> okAddr) then
    AluReg(Op, W, FPhys[Dst.Reg], Src)
  else if (Dst.Kind = okMem) and (Src.Kind in [okReg, okImm]) then
  begin
    // In x17, then back (8 bits: the low byte of a 32-bit operation); the
    // address in x16 once where it takes more than the instruction.
    var Size := A64Bytes[W];
    var B: Integer := FPhys[Dst.Reg];
    var Dsp := Dst.Disp;
    var B1 := B;
    var D1 := Dsp;
    if not Direct(B1, D1, Size) then
    begin
      LoadImm(True, aIP0, UInt64(Int64(Dsp)));
      I($8B000000 or (aIP0 shl 16) or (Cardinal(B) shl 5) or aIP0);                              // add x16, B, x16
      B := aIP0;
      Dsp := 0;
    end;
    LoadStore(False, Size, aIP1, B, Dsp);
    AluReg(Op, W, aIP1, Src);
    LoadStore(True, Size, aIP1, B, Dsp);
  end
  else
    raise EInvalidOpException.Create('JIT: no such operation');
end;

procedure TJitAsmA64.AluDouble(Op: TJitDoubleAlu; const Dst, Src: TJitOp);
const
  Opcodes: array[TJitDoubleAlu] of Cardinal = ($1E602800, $1E603800, $1E600800, $1E601800);
begin
  if (Dst.Kind <> okMem) or (Src.Kind <> okMem) then
    raise EInvalidOpException.Create('JIT: double arithmetic requires memory operands');
  LoadStore(False, 8, aTmp, FPhys[Dst.Reg], Dst.Disp);
  I($9E670104); // fmov d4,x8
  LoadStore(False, 8, aTmp, FPhys[Src.Reg], Src.Disp);
  I($9E670105); // fmov d5,x8
  I(Opcodes[Op] or (5 shl 16) or (4 shl 5) or 4);
  I($9E660088); // fmov x8,d4
  LoadStore(True, 8, aTmp, FPhys[Dst.Reg], Dst.Disp);
end;

function TJitAsmA64.HasNormalSingle: Boolean;
begin
  Result := (FPhys[jrT0] = 0) and (FPhys[jrT1] = 9) and (FPhys[jrT3] = 11) and
    (FPhys[jrT4] = 12) and (FPhys[jrT5] = 13);
end;

procedure TJitAsmA64.NormalSingle(Op: TJitDoubleAlu; Slow: TJitLabel);
const
  SingleOp: array[TJitDoubleAlu] of Cardinal = ($1E212802, $1E213802, $1E210802, $1E211802);
  DoubleOp: array[jdAdd..jdMul] of Cardinal = ($1E612803, $1E613803, $1E610803);
begin
  if not HasNormalSingle then
    raise EInvalidOpException.Create('Unsupported normal single operation');
  // Validate both exponents before any floating point arithmetic.
  I($5317780B); // ubfx w11,w0,#23,#8
  I($5317792C); // ubfx w12,w9,#23,#8
  I($1E270000); // fmov s0,w0
  I($1E270121); // fmov s1,w9
  if Op in [jdAdd, jdSub] then
  begin
    // A signed zero leaves the other magnitude unchanged. Borrow
    // its exponent for validation and for the inexact gap test.
    I($7200781F); // tst w0,#0x7fffffff
    I($1A8C116B); // csel w11,w11,w12,ne
    I($7200793F); // tst w9,#0x7fffffff
    I($1A8B118C); // csel w12,w12,w11,ne
  end;
  I($5100056B); // sub w11,w11,#1
  I($5100058C); // sub w12,w12,#1
  Branch(jcAboveEq, jw32, JT3, JImm(254), Slow);
  Branch(jcAboveEq, jw32, JT4, JImm(254), Slow);
  I(SingleOp[Op]); // s2 := s0 op s1
  I($1E22C000); // fcvt d0,s0
  I($1E22C021); // fcvt d1,s1
  I($1E260040); // fmov w0,s2
  I($1E22C042); // fcvt d2,s2
  if Op = jdDiv then
    I($1E610843) // fmul d3,d2,d1: exact product of two single values
  else
    I(DoubleOp[Op]); // d3 := d0 op d1
  I($5317780D); // ubfx w13,w0,#23,#8
  I($510009AD); // sub w13,w13,#2
  if Op = jdDiv then
    I($1E602060) // fcmp d3,d0
  else
    I($1E632040); // fcmp d2,d3
  I($1A9F07E9); // cset w9,ne
  if Op in [jdAdd, jdSub] then
  begin
    // A product has at most 48 significant bits. A sum is exact in
    // double for a gap <= 28, otherwise it is always inexact in single.
    I($4B0C016B); // sub w11,w11,w12
    I($1100716B); // add w11,w11,#28
    I($7100E17F); // cmp w11,#56
    I($1A9F9529); // csinc w9,w9,wzr,ls
  end;
  Branch(jcAboveEq, jw32, JT5, JImm(252), Slow);
end;

procedure TJitAsmA64.CompareSingle(Greater: Boolean; Slow: TJitLabel);
begin
  if not HasNormalSingle then
    raise EInvalidOpException.Create('Unexpected A64 register map');
  I($5317780B); // ubfx w11,w0,#23,#8
  I($5317792C); // ubfx w12,w9,#23,#8
  I($1E270000); // fmov s0,w0
  I($1E270121); // fmov s1,w9
  // Exponent zero is valid only for signed zeros.
  I($7200781F); // tst w0,#0x7fffffff
  I($1A9F156B); // csinc w11,w11,wzr,ne
  I($7200793F); // tst w9,#0x7fffffff
  I($1A9F158C); // csinc w12,w12,wzr,ne
  I($5100056B); // sub w11,w11,#1
  I($5100058C); // sub w12,w12,#1
  Branch(jcAboveEq, jw32, JT3, JImm(254), Slow);
  Branch(jcAboveEq, jw32, JT4, JImm(254), Slow);
  I($1E212000); // fcmp s0,s1
  if Greater then
    I($1A9FD7E0) // cset w0,gt
  else
    I($1A9F17E0); // cset w0,eq
end;

procedure TJitAsmA64.AccumulateSingle(Slow: TJitLabel);
begin
  if not HasNormalSingle then
    raise EInvalidOpException.Create('Unexpected A64 register map');
  I($1E270162); // fmov s2,w11
  I($5317796D); // ubfx w13,w11,#23,#8
  I($5317780B); // ubfx w11,w0,#23,#8
  I($5317792C); // ubfx w12,w9,#23,#8
  I($1E270000); // fmov s0,w0
  I($1E270121); // fmov s1,w9
  I($510005AD); // sub w13,w13,#1
  I($5100056B); // sub w11,w11,#1
  I($5100058C); // sub w12,w12,#1
  Branch(jcAboveEq, jw32, JT5, JImm(254), Slow);
  Branch(jcAboveEq, jw32, JT3, JImm(254), Slow);
  Branch(jcAboveEq, jw32, JT4, JImm(254), Slow);
  // Match OpFMACChecked, including both exactness checks. The
  // product fits in binary64 and the sum rounds before conversion.
  I($1E22C000); // fcvt d0,s0
  I($1E22C021); // fcvt d1,s1
  I($1E22C042); // fcvt d2,s2
  I($1E610843); // fmul d3,d2,d1
  I($1E602864); // fadd d4,d3,d0
  I($1E624085); // fcvt s5,d4
  I($1E633886); // fsub d6,d4,d3
  I($1E603887); // fsub d7,d4,d0
  I($1E22C0A2); // fcvt d2,s5
  I($1E2600A0); // fmov w0,s5
  I($1E6020C0); // fcmp d6,d0
  I($1E6304E0); // fccmp d7,d3,#0,eq
  I($1E640440); // fccmp d2,d4,#0,eq
  I($1A9F07E9); // cset w9,ne
  I($5317780D); // ubfx w13,w0,#23,#8
  I($510009AD); // sub w13,w13,#2
  Branch(jcAboveEq, jw32, JT5, JImm(252), Slow);
end;

procedure TJitAsmA64.ConvertSingle32(ToSingle: Boolean; Slow: TJitLabel);
begin
  if not HasNormalSingle then
    raise EInvalidOpException.Create('Unexpected A64 register map');
  if ToSingle then
  begin
    I($1E220000); // scvtf s0,w0
    I($1E620001); // scvtf d1,w0
    I($1E22C002); // fcvt d2,s0
    I($1E612040); // fcmp d2,d1
    I($1A9F07E9); // cset w9,ne
    I($1E260000); // fmov w0,s0
  end
  else
  begin
    // |x| < 2^31. The negative endpoint is handled by the caller.
    I($1200780B); // and w11,w0,#0x7fffffff
    Branch(jcAboveEq, jw32, JT3, JImm($4F000000), Slow);
    I($1E270000); // fmov s0,w0
    I($1E380000); // fcvtzs w0,s0
    Move(jw32, JT1, JImm(0));
  end;
end;

function TJitAsmA64.HasFusedDouble: Boolean;
begin
  Result := True;
end;

procedure TJitAsmA64.FusedDouble(const Dst, A, B, C: TJitOp);
begin
  if (Dst.Kind <> okMem) or (A.Kind <> okMem) or (B.Kind <> okMem) or (C.Kind <> okMem) then
    raise EInvalidOpException.Create('JIT: fused double arithmetic requires memory operands');
  LoadStore(False, 8, aTmp, FPhys[A.Reg], A.Disp);
  I($9E670104); // fmov d4,x8
  LoadStore(False, 8, aTmp, FPhys[C.Reg], C.Disp);
  I($9E670105); // fmov d5,x8
  LoadStore(False, 8, aTmp, FPhys[B.Reg], B.Disp);
  I($9E670106); // fmov d6,x8
  I($1F451884); // fmadd d4,d4,d5,d6
  I($9E660088); // fmov x8,d4
  LoadStore(True, 8, aTmp, FPhys[Dst.Reg], Dst.Disp);
end;

procedure TJitAsmA64.RoundDoubleToSingle(const Value: TJitOp);
begin
  if Value.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: floating-point narrowing requires memory');
  LoadStore(False, 8, aTmp, FPhys[Value.Reg], Value.Disp);
  I($9E670104); // fmov d4,x8
  I($1E624084); // fcvt s4,d4
  I($1E22C084); // fcvt d4,s4
  I($9E660088); // fmov x8,d4
  LoadStore(True, 8, aTmp, FPhys[Value.Reg], Value.Disp);
end;

procedure TJitAsmA64.SqrtDouble(const Value: TJitOp);
begin
  LoadStore(False, 8, aTmp, FPhys[Value.Reg], Value.Disp);
  I($9E670104); // fmov d4,x8
  I($1E61C084); // fsqrt d4,d4
  I($9E660088); // fmov x8,d4
  LoadStore(True, 8, aTmp, FPhys[Value.Reg], Value.Disp);
end;

procedure TJitAsmA64.WidenSingleToDouble(const Value: TJitOp);
begin
  if Value.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: floating-point widening requires memory');
  LoadStore(False, 4, aTmp, FPhys[Value.Reg], Value.Disp);
  I($1E270104); // fmov s4,w8
  I($1E22C084); // fcvt d4,s4
  I($9E660088); // fmov x8,d4
  LoadStore(True, 8, aTmp, FPhys[Value.Reg], Value.Disp);
end;

procedure TJitAsmA64.Signed32ToDouble(const Dest: TJitOp; Src: TJitReg);
begin
  I($1E620004 or (Cardinal(FPhys[Src]) shl 5)); // scvtf d4,wSrc
  I($9E660088); // fmov x8,d4
  LoadStore(True, 8, aTmp, FPhys[Dest.Reg], Dest.Disp);
end;

procedure TJitAsmA64.DoubleToInt32(Dest: TJitReg; const Src: TJitOp; Nearest: Boolean);
begin
  LoadStore(False, 8, aTmp, FPhys[Src.Reg], Src.Disp);
  I($9E670104); // fmov d4,x8
  if Nearest then
    I($1E600080 or Cardinal(FPhys[Dest])) // fcvtns wDest,d4
  else
    I($1E780080 or Cardinal(FPhys[Dest])); // fcvtzs wDest,d4
end;

procedure TJitAsmA64.LoadSigned16(Dst: TJitReg; const Src: TJitOp);
begin
  var R := Cardinal(FPhys[Dst]);
  LoadStore(False, 2, R, FPhys[Src.Reg], Src.Disp);
  I($13003C00 or (R shl 5) or R); // sxth wD, wD
end;

procedure TJitAsmA64.StoreNative16(const Dest: TJitOp; Src: TJitReg);
begin
  LoadStore(True, 2, FPhys[Src], FPhys[Dest.Reg], Dest.Disp);
end;

procedure TJitAsmA64.ByteSwap32(Reg: TJitReg);
begin
  var R := Cardinal(FPhys[Reg]);
  I($5AC00800 or (R shl 5) or R); // rev wD, wD
end;

procedure TJitAsmA64.ByteSwap64(Reg: TJitReg);
begin
  var R := Cardinal(FPhys[Reg]);
  I($DAC00C00 or (R shl 5) or R); // rev xD,xD
end;

procedure TJitAsmA64.LoadBE16(Dst: TJitReg; const Src: TJitOp; Signed: Boolean);
begin
  if Src.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: big-endian word load requires a memory operand');
  var R := Cardinal(FPhys[Dst]);
  LoadStore(False, 2, R, FPhys[Src.Reg], Src.Disp);
  I($5AC00400 or (R shl 5) or R); // rev16 wD, wD
  if Signed then
    I($13003C00 or (R shl 5) or R); // sxth wD, wD
end;

procedure TJitAsmA64.Multiply32(Dst, Src: TJitReg);
begin
  var R := Cardinal(FPhys[Dst]);
  I($1B007C00 or (Cardinal(FPhys[Src]) shl 16) or (R shl 5) or R); // mul wD, wD, wS
end;

procedure TJitAsmA64.Multiply64(Dst, Src: TJitReg);
begin
  var R := Cardinal(FPhys[Dst]);
  I($9B007C00 or (Cardinal(FPhys[Src]) shl 16) or (R shl 5) or R);
end;

procedure TJitAsmA64.Divide32(Signed: Boolean);
begin
  var R := Cardinal(FPhys[jrT0]);
  I($1AC00800 or (Cardinal(Ord(Signed)) shl 10) or (Cardinal(FPhys[jrT1]) shl 16) or (R shl 5) or R);
end;

procedure TJitAsmA64.DivideUnsigned64;
begin
  var R := Cardinal(FPhys[jrT0]);
  I($9AC00800 or (Cardinal(FPhys[jrT1]) shl 16) or (R shl 5) or R);
end;

procedure TJitAsmA64.CountLeadingZeros32(Reg: TJitReg);
begin
  var R := Cardinal(FPhys[Reg]);
  I($5AC01000 or (R shl 5) or R);
end;

procedure TJitAsmA64.Shift32ByT1(Op: TJitShift; Dst: TJitReg);
begin
  var R := Cardinal(FPhys[Dst]);
  I($1AC02000 or (Cardinal(Ord(Op)) shl 10) or (Cardinal(FPhys[jrT1]) shl 16) or (R shl 5) or R);
end;

procedure TJitAsmA64.StoreFixed32(const Dst: TJitOp; Src: TJitReg; Fraction: Integer);
begin
  const Value: Cardinal = 4;
  var R := Cardinal(FPhys[Src]);
  if Fraction = 0 then
    I($1E220000 or (R shl 5) or Value) // scvtf s4, wS
  else
    I($1E020000 or (Cardinal(64 - Fraction) shl 10) or (R shl 5) or Value); // scvtf s4, wS, #fraction
  var B: Integer := FPhys[Dst.Reg];
  var Disp := Dst.Disp;
  if (Disp >= 0) and (Disp mod 4 = 0) and (Disp div 4 < 4096) then
    I($BD000000 or (Cardinal(Disp div 4) shl 10) or (Cardinal(B) shl 5) or Value)
  else
  begin
    AddImm(True, aIP0, B, Disp);
    I($BD000000 or (Cardinal(aIP0) shl 5) or Value);
  end;
end;

procedure TJitAsmA64.Shift(Op: TJitShift; W: TJitWidth; Dst: TJitReg; Count: Integer);
begin
  // lsl, lsr #Count as ubfm, asr as sbfm (8 bits: as x64's, 32).
  var R := Cardinal(FPhys[Dst]);
  var C := Cardinal(Count);
  if W = jw64 then
    case Op of
      jsShl:
        I($D3400000 or (((64 - C) and 63) shl 16) or ((63 - C) shl 10) or (R shl 5) or R);
      jsShr:
        I($D3400000 or (C shl 16) or (63 shl 10) or (R shl 5) or R);
      jsSar:
        I($93400000 or (C shl 16) or (63 shl 10) or (R shl 5) or R);
    end
  else
    case Op of
      jsShl:
        I($53000000 or (((32 - C) and 31) shl 16) or ((31 - C) shl 10) or (R shl 5) or R);
      jsShr:
        I($53000000 or (C shl 16) or (31 shl 10) or (R shl 5) or R);
      jsSar:
        I($13000000 or (C shl 16) or (31 shl 10) or (R shl 5) or R);
    end;
end;

procedure TJitAsmA64.ShiftVariable(Op: TJitShift; W: TJitWidth; Dst: TJitReg);
const
  Opcode: array[TJitShift] of Cardinal = ($1AC02000, $1AC02400, $1AC02800);
begin
  var R := Cardinal(FPhys[Dst]);
  var Sf := Cardinal(Ord(W = jw64)) shl 31;
  I(Sf or Opcode[Op] or (Cardinal(FPhys[jrT1]) shl 16) or (R shl 5) or R);
end;

procedure TJitAsmA64.SignExtend(W: TJitWidth; Dst: TJitReg);
begin
  // sxtb, sxtw (sbfm Xd, Xn, #0, #7 or #31)
  var R := Cardinal(FPhys[Dst]);
  case W of
    jw8:
      I($93401C00 or (R shl 5) or R);
    jw32:
      I($93407C00 or (R shl 5) or R);
  end;
end;

procedure TJitAsmA64.EmitCompare(W: TJitWidth; const A, B: TJitOp);
begin
  if W = jw8 then
  begin
    // The bytes in the top of 32-bit registers (lsl #24): their signed and
    // unsigned order both hold.
    var RA := Fetch(jw8, A, aIP1);
    I($53000000 or (8 shl 16) or (7 shl 10) or (Cardinal(RA) shl 5) or aIP1);                   // lsl w17, wA, #24
    var RB := aTmp;
    if B.Kind = okImm then
    begin
      if Byte(B.Imm) = 0 then
        RB := aZR
      else
        LoadImm(False, aTmp, UInt64(Byte(B.Imm)) shl 24);
    end
    else
    begin
      var R := Fetch(jw8, B, aTmp);
      I($53000000 or (8 shl 16) or (7 shl 10) or (Cardinal(R) shl 5) or aTmp);                  // lsl w8, wB, #24
    end;
    I($6B000000 or (Cardinal(RB) shl 16) or (aIP1 shl 5) or aZR);                                // cmp w17, wB
    Exit;
  end;
  var Sf := Cardinal(Ord(W = jw64)) shl 31;
  var RA := Fetch(W, A, aIP1);
  if B.Kind = okImm then
  begin
    // (As x64's: 32 bits compare a 32-bit constant.)
    var V := B.Imm;
    if W = jw32 then
      V := Integer(V);
    if (V >= 0) and (V < 4096) then
      I(Sf or $71000000 or (Cardinal(V) shl 10) or (Cardinal(RA) shl 5) or aZR)                 // cmp
    else if (V < 0) and (V > -4096) then
      I(Sf or $31000000 or (Cardinal(-V) shl 10) or (Cardinal(RA) shl 5) or aZR)                // cmn
    else
    begin
      LoadImm(W = jw64, aTmp, UInt64(V));
      I(Sf or $6B000000 or (aTmp shl 16) or (Cardinal(RA) shl 5) or aZR);
    end;
  end
  else
  begin
    var RB := Fetch(W, B, aTmp);
    I(Sf or $6B000000 or (Cardinal(RB) shl 16) or (Cardinal(RA) shl 5) or aZR);
  end;
end;

procedure TJitAsmA64.EmitTest(W: TJitWidth; const A, B: TJitOp);
begin
  // tst: a bitmask constant where it is one (8 bits: of the low byte); 8
  // bits of two registers: and, then tst #$FF.
  var Sf := Cardinal(Ord(W = jw64)) shl 31;
  var RA := Fetch(W, A, aIP1);
  var Mask: UInt64 := 0;
  var HasMask := False;
  if B.Kind = okImm then
  begin
    HasMask := True;
    Mask := UInt64(B.Imm);
    if W = jw8 then
      Mask := Mask and $FF
    else if W = jw32 then
      Mask := Mask and $FFFFFFFF;
  end
  else if (W = jw8) and (B.Kind = okReg) and (FPhys[B.Reg] = RA) and (A.Kind = okReg) then
  begin
    HasMask := True;
    Mask := $FF;
  end;
  var Bits: Cardinal;
  if HasMask and A64LogicalImm(Mask, W = jw64, Bits) then
  begin
    I(Sf or $72000000 or Bits or (Cardinal(RA) shl 5) or aZR);
    Exit;
  end;
  var RB: Integer;
  if HasMask then
  begin
    RB := aTmp;
    LoadImm(W = jw64, aTmp, Mask);
  end
  else
    RB := Fetch(W, B, aTmp);
  if W = jw8 then
  begin
    I($0A000000 or (Cardinal(RB) shl 16) or (Cardinal(RA) shl 5) or aTmp);                       // and w8, wA, wB
    I($72001C00 or (aTmp shl 5) or aZR);                                                         // tst w8, #$FF
  end
  else
    I(Sf or $6A000000 or (Cardinal(RB) shl 16) or (Cardinal(RA) shl 5) or aZR);                 // tst
end;

function TJitAsmA64.EmitJumpIf(Cond: TJitCond): NativeInt;
begin
  // b.cond to a label: within the function (1 MB).
  Result := Offset;
  I($54000000 or A64Cond[Cond]);
end;

function TJitAsmA64.EmitJump: NativeInt;
begin
  Result := Offset;
  I($14000000);
end;

procedure TJitAsmA64.EmitJumpIfTo(Cond: TJitCond; Target: NativeInt);
begin
  // To code written before: b.cond within 1 MB, else b.<opposite> over a b
  // (128 MB: the buffer).
  var Delta := (Target - Offset) div 4;
  if (Delta >= -$40000) and (Delta < $40000) then
    I($54000000 or ((Cardinal(Delta) and $7FFFF) shl 5) or A64Cond[Cond])
  else
  begin
    I($54000000 or (2 shl 5) or (A64Cond[Cond] xor 1));
    PatchJump(EmitJump, Target);
  end;
end;

function A64Short(Ins: Cardinal): Boolean; inline;
begin
  // b.cond, cbz, cbnz: a 19-bit offset in bits 5..23.
  Result := ((Ins and $FF000010) = $54000000) or ((Ins and $7E000000) = $34000000);
end;

function TJitAsmA64.EmitTestJump(Cond: TJitCond; W: TJitWidth; const A, B: TJitOp): NativeInt;
begin
  // LDRB zero-extends the byte, so testing a complete memory operand
  // needs no additional TST. A byte held in a register still needs it.
  if Cond in [jcEq, jcNe] then
  begin
    var Reg: Integer;
    if (W <> jw8) and (A.Kind = okReg) and (B.Kind = okReg) and (A.Reg = B.Reg) then
      Reg := FPhys[A.Reg]
    else if (A.Kind = okMem) and (B.Kind = okImm) and
      ((B.Imm = -1) or ((W = jw8) and (B.Imm = $FF))) then
      Reg := Fetch(W, A, aIP1)
    else
      Exit(inherited EmitTestJump(Cond, W, A, B));
    Result := Offset;
    I((Cardinal(Ord(W = jw64)) shl 31) or $34000000 or (Cardinal(Ord(Cond = jcNe)) shl 24) or Cardinal(Reg));
    Exit;
  end;
  Result := inherited EmitTestJump(Cond, W, A, B);
end;

procedure TJitAsmA64.PatchJump(Field, Target: NativeInt);
begin
  var Ins := PCardinal(Base + Field)^;
  var Delta := (Target - Field) div 4;
  if A64Short(Ins) then
  begin
    if (Delta < -$40000) or (Delta >= $40000) then
      raise EInvalidOpException.Create('JIT: a branch out of reach');
    PCardinal(Base + Field)^ := (Ins and $FF00001F) or ((Cardinal(Delta) and $7FFFF) shl 5);
  end
  else
  begin
    if (Delta < -$2000000) or (Delta >= $2000000) then
      raise EInvalidOpException.Create('JIT: a jump out of reach');
    PCardinal(Base + Field)^ := $14000000 or (Cardinal(Delta) and $3FFFFFF);
  end;
end;

function TJitAsmA64.JumpTargetOf(Field: NativeInt): NativeInt;
begin
  var Ins := PCardinal(Base + Field)^;
  var Delta: NativeInt;
  if A64Short(Ins) then
  begin
    Delta := NativeInt((Ins shr 5) and $7FFFF);
    if Delta >= $40000 then
      Dec(Delta, $80000);
  end
  else
  begin
    Delta := NativeInt(Ins and $3FFFFFF);
    if Delta >= $2000000 then
      Dec(Delta, $4000000);
  end;
  Result := Field + Delta * 4;
end;

procedure TJitAsmA64.MoveArgs(const Args: array of TJitOp);
begin
  // The arguments into x0..x3: x0 last, since T0 is there (no role is in
  // x1..x3).
  if Length(Args) > 4 then
    raise EInvalidOpException.Create('JIT: too many arguments');
  for var N := 1 to Length(Args) do
  begin
    var K := N mod Length(Args);
    case Args[K].Kind of
      okReg:
        if FPhys[Args[K].Reg] <> K then
          MovReg(True, K, FPhys[Args[K].Reg]);
      okImm:
        LoadImm(True, K, UInt64(Args[K].Imm));
      okMem:
        LoadStore(False, 8, K, FPhys[Args[K].Reg], Args[K].Disp);
      okAddr:
        AddImm(True, K, FPhys[Args[K].Reg], Args[K].Disp);
    end;
  end;
end;

procedure TJitAsmA64.Call(Routine: Pointer; const Args: array of TJitOp);
begin
  if FLeaf then
    raise EInvalidOpException.Create('JIT leaf: calls are not supported');
  MoveArgs(Args);
  var Delta := (NativeInt(Routine) - NativeInt(Here)) div 4;
  if ((NativeUInt(Routine) and 3) = 0) and (Delta >= -$2000000) and (Delta < $2000000) then
    I($94000000 or (Cardinal(Delta) and $3FFFFFF))                                               // bl
  else
  begin
    LoadImm(True, aIP0, UInt64(NativeUInt(Routine)));
    I($D63F0000 or (aIP0 shl 5));                                                               // blr x16
  end;
  if FPhys[jrT0] <> 0 then
    MovReg(True, FPhys[jrT0], 0);
end;

procedure TJitAsmA64.CallAt(const Routine: TJitOp; const Args: array of TJitOp);
begin
  if FLeaf then
    raise EInvalidOpException.Create('JIT leaf: calls are not supported');
  if Routine.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: no such call');
  MoveArgs(Args);
  LoadStore(False, 8, aIP0, FPhys[Routine.Reg], Routine.Disp);
  I($D63F0000 or (aIP0 shl 5));                                                                 // blr x16
  if FPhys[jrT0] <> 0 then
    MovReg(True, FPhys[jrT0], 0);
end;

procedure TJitAsmA64.JumpIndirect(const Target: TJitOp);
begin
  I($D61F0000 or (Cardinal(Fetch(jw64, Target, aIP0)) shl 5));                                  // br
end;

procedure TJitAsmA64.Enter;
begin
  if FLeaf then
  begin
    // Copy Ctx first: jrSelf uses the original x1 argument register.
    MovReg(True, FPhys[jrCtx], 1);
    MovReg(True, FPhys[jrSelf], 0);
    Exit;
  end;
  I($A9BA7BFD);               // stp x29, x30, [sp, #-96]!
  I($910003FD);               // mov x29, sp
  I($A90153F3);               // stp x19, x20, [sp, #16]
  I($A9025BF5);               // stp x21, x22, [sp, #32]
  I($A90363F7);               // stp x23, x24, [sp, #48]
  I($A9046BF9);               // stp x25, x26, [sp, #64]
  I($A90573FB);               // stp x27, x28, [sp, #80]
  MovReg(True, FPhys[jrSelf], 0);
  MovReg(True, FPhys[jrCtx], 1);
  I($91402279);               // add x25, x19, #8, lsl #12
  for var K := 0 to FWins - 1 do
    // add xW, x19, #Base shr 12, lsl #12
    I($91400000 or (Cardinal(FWinBase[K] shr 12) shl 10) or (19 shl 5) or Cardinal(A64WinReg[K]));
end;

procedure TJitAsmA64.Leave(const Value: TJitOp);
begin
  if Value.Kind = okReg then
  begin
    if FPhys[Value.Reg] <> 0 then
      MovReg(True, 0, FPhys[Value.Reg]);
  end
  else
    Fetch(jw64, Value, 0);
  if FLeaf then
  begin
    I($D65F03C0);             // ret; SP, FP, LR and x19..x28 unchanged
    Exit;
  end;
  I($A94573FB);               // ldp x27, x28, [sp, #80]
  I($A9446BF9);               // ldp x25, x26, [sp, #64]
  I($A94363F7);               // ldp x23, x24, [sp, #48]
  I($A9425BF5);               // ldp x21, x22, [sp, #32]
  I($A94153F3);               // ldp x19, x20, [sp, #16]
  I($A8C67BFD);               // ldp x29, x30, [sp], #96
  I($D65F03C0);               // ret
end;

procedure TJitAsmA64.EnterJump;
begin
  if FLeaf then
    raise EInvalidOpException.Create('JIT leaf: EnterJump is not supported');
  Enter;
  MovReg(True, FPhys[jrT1], 3);
  I($D61F0000 or (2 shl 5));  // br x2
end;

{$IF JitSupported and Defined(MSWINDOWS)}

{ Win64 }

function RtlAddFunctionTable(FunctionTable: Pointer; EntryCount: DWORD; BaseAddress: UInt64): BOOL; stdcall; external kernel32;

function RtlDeleteFunctionTable(FunctionTable: Pointer): BOOL; stdcall; external kernel32;

type
  // The Win64 convention: arguments in RCX, RDX, R8, R9, the result in RAX;
  // RBX, RSI, RDI, R12..R15 kept by a callee (the fixed roles); 32 bytes of
  // shadow space above the return address, RSP 16-aligned at a call. Every
  // non-leaf function has Enter's frame, so one unwind entry covers the buffer.
  TJitAsmWin64 = class(TJitAsmX64)
  private
    FTable: array[0..0] of record
      BeginAddress, EndAddress, UnwindData: Cardinal;
    end;
    FRegistered, FExtraSaved, FCompact: Boolean;
    // The host has SSE4.1 (BLENDPS for masked stores).
    FBlend, FMixedKeep: Boolean;
    FVectorMaskAt: array[0..15] of NativeInt;
    procedure VectorRIP(const Opcode: array of Byte; Reg: Integer; At: NativeInt);
    procedure VectorIndexed(Opcode: Byte; V: TJitVector; Base, Index: TJitReg);
    procedure VectorHighMove(Dst, Src: Integer);
    procedure VectorHighStore(const Dst: TJitOp; Src: Integer);
  protected
    function Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte; override;
    procedure Release(Base: PByte); override;
    procedure FlushCode(P: PByte; Len: NativeInt); override;
    procedure MakeExecutable; override;
  public
    constructor Create(Size: NativeInt; Sealable: Boolean = False; ExtraSaved: Boolean = False; MixedKeep: Boolean = False;
      Compact: Boolean = False);
    function HasS4: Boolean; override;
    procedure Enter; override;
    procedure Leave(const Value: TJitOp); override;
    function HasVectors: Boolean; override;
    procedure VectorLoad(Dst: TJitVector; const Src: TJitOp); override;
    procedure VectorStore(const Dst: TJitOp; Src: TJitVector; Mask: Byte = 15); override;
    procedure VectorLoadIndexed(Dst: TJitVector; Base, Index: TJitReg); override;
    procedure VectorStoreIndexed(Base, Index: TJitReg; Src: TJitVector); override;
    procedure VectorBroadcast(Dst: TJitVector; const Src: TJitOp); override;
    procedure VectorShuffle(Dst, Src: TJitVector; Pattern: Byte); override;
    procedure VectorShufflePair(Dst, Src: TJitVector; Pattern: Byte); override;
    procedure VectorAlu(Op: TJitVectorAlu; Dst, Src: TJitVector); override;
    procedure VectorMask(Op: TJitVectorMask; Dst: TJitReg; Src: TJitVector); override;
    procedure VectorCall(NativeRoutine, ModelRoutine: Pointer; const Context: TJitOp); override;
    procedure VectorCallAt(const NativeRoutine: TJitOp; ModelRoutine: Pointer; const Context: TJitOp); override;
    function VectorKeepCount: Integer; override;
    function VectorStableKeepCount: Integer; override;
    procedure VectorKeep(Slot: Integer; Src: TJitVector); override;
    procedure VectorTake(Dst: TJitVector; Slot: Integer); override;
    procedure VectorStoreKept(const Dst: TJitOp; Slot: Integer); override;
    procedure VectorBlend(Dst, Src: TJitVector; Mask: Byte); override;
    function InvokeKeeping(Code: Pointer; A0, A1: NativeUInt): NativeInt; override;
  end;

const
  // UNWIND_INFO at the start of the buffer, for Enter: version 1, no flags,
  // 13-byte prologue, 7 codes (padded to 8), no frame register. Codes
  // (offset after the instruction, op | info shl 4), last first: sub rsp,40
  // (ALLOC_SMALL 4), push rdi, r14, r13, r12, rsi, rbx.
  UnwindInfo: array[0..19] of Byte = (
    $01, 13, 7, 0,
    13, $42,          // ALLOC_SMALL (40 - 8) / 8 = 4
    9, $70,           // PUSH_NONVOL RDI
    8, $E0,           // PUSH_NONVOL R14
    6, $D0,           // PUSH_NONVOL R13
    4, $C0,           // PUSH_NONVOL R12
    2, $60,           // PUSH_NONVOL RSI
    1, $30,           // PUSH_NONVOL RBX
    0, 0);
  // The optional R15 save replaces eight bytes of stack allocation.
  ExtraUnwindInfo: array[0..19] of Byte = (
    $01, 15, 8, 0,
    15, $32,          // ALLOC_SMALL (32 - 8) / 8 = 3
    11, $F0,          // PUSH_NONVOL R15
    9, $70,
    8, $E0,
    6, $D0,
    4, $C0,
    2, $60,
    1, $30);
  Win64MagnitudeAt = SizeOf(UnwindInfo);
  Win64CodeStart = 64;

// CPUID leaf 1: ECX bit 19.
function HostSSE41: Boolean;
asm
        .       NOFRAME
        mov     r10, rbx                       // CPUID clobbers nonvolatile RBX
        mov     eax, 1
        cpuid
        SHR     ecx, 19
        AND     ecx, 1
        mov     eax, ecx
        mov     rbx, r10
end;

constructor TJitAsmWin64.Create(Size: NativeInt; Sealable, ExtraSaved, MixedKeep, Compact: Boolean);
const
  Phys: array[TJitReg] of Byte = (rBX, rSI, rDI, r12, r13, r14, rAX, rCX, rDX, r8, r9, r10, r11, r15);
begin
  FBlend := HostSSE41;
  FExtraSaved := ExtraSaved;
  FMixedKeep := MixedKeep and FBlend;
  for var R := Low(TJitReg) to High(TJitReg) do
    FPhys[R] := Phys[R];
  FCompact := Compact;
  if Compact then
  begin
    FPhys[jrSelf] := rCX;
    FPhys[jrCtx] := rDX;
    FPhys[jrT1] := r9;
    FPhys[jrT2] := r10;
  end;
  FArgs[0] := rCX;
  FArgs[1] := rDX;
  FArgs[2] := r8;
  FArgs[3] := r9;
  inherited Create(Size, Sealable);
end;

function TJitAsmWin64.HasS4: Boolean;
begin
  Result := FExtraSaved;
end;

function TJitAsmWin64.Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte;
var
  Protection: DWORD;
begin
  // Mutable caches keep compiling while their previously emitted code runs.
  if FSealable then
    Protection := PAGE_READWRITE
  else
    Protection := PAGE_EXECUTE_READWRITE;
  Result := VirtualAlloc(nil, Size, MEM_COMMIT or MEM_RESERVE, Protection);
  if Result = nil then
    RaiseLastOSError;
  if FCompact then
  begin
    // The Windows unwinder treats an unregistered leaf as a plain return.
    CodeStart := Win64CodeStart;
    Exit;
  end;
  if FExtraSaved then
    System.Move(ExtraUnwindInfo, Result^, SizeOf(ExtraUnwindInfo))
  else
    System.Move(UnwindInfo, Result^, SizeOf(UnwindInfo));
  PCardinal(Result + Win64MagnitudeAt)^ := $7FFFFFFF;
  FTable[0].BeginAddress := Win64CodeStart;
  FTable[0].EndAddress := Cardinal(Size);
  FTable[0].UnwindData := 0;
  FRegistered := RtlAddFunctionTable(@FTable, 1, UInt64(Result));
  CodeStart := Win64CodeStart;
end;

procedure TJitAsmWin64.Release(Base: PByte);
begin
  if FRegistered then
    RtlDeleteFunctionTable(@FTable);
  VirtualFree(Base, 0, MEM_RELEASE);
end;

procedure TJitAsmWin64.FlushCode(P: PByte; Len: NativeInt);
begin
  // (x64 keeps the instruction cache coherent; Windows asks for the call for
  // code written at run time.)
  if not FlushInstructionCache(GetCurrentProcess, P, Len) and FSealable then
    RaiseLastOSError;
end;

procedure TJitAsmWin64.MakeExecutable;
var
  PreviousProtection: DWORD;
begin
  if not FRegistered then
    raise EInvalidOpException.Create('JIT: unable to register Win64 unwind information');
  if not VirtualProtect(Base, Size, PAGE_EXECUTE_READ, PreviousProtection) then
    RaiseLastOSError;
end;

procedure TJitAsmWin64.Enter;
begin
  if FCompact then
    Exit;
  FillChar(FVectorMaskAt, SizeOf(FVectorMaskAt), 0);
  Emit([$53]);                // push rbx
  Emit([$56]);                // push rsi
  Emit([$41, $54]);           // push r12
  Emit([$41, $55]);           // push r13
  Emit([$41, $56]);           // push r14
  Emit([$57]);                // push rdi
  if FExtraSaved then
  begin
    Emit([$41, $57]);          // push r15
    Emit([$48, $83, $EC, 32]); // sub rsp, 32
  end
  else
    Emit([$48, $83, $EC, 40]); // sub rsp, 40
  MoveX(jw64, X64Reg(FPhys[jrSelf]), X64Reg(FArgs[0]));
  MoveX(jw64, X64Reg(FPhys[jrCtx]), X64Reg(FArgs[1]));
end;

procedure TJitAsmWin64.Leave(const Value: TJitOp);
begin
  MoveX(jw64, X64Reg(rAX), X(Value));
  if FCompact then
  begin
    Emit([$C3]);
    Exit;
  end;
  if FExtraSaved then
    // add rsp, 32; pop r15, rdi, r14, r13, r12, rsi, rbx; ret
    Emit([$48, $83, $C4, 32, $41, $5F, $5F, $41, $5E, $41, $5D, $41, $5C, $5E, $5B, $C3])
  else
    // add rsp, 40; pop rdi, r14, r13, r12, rsi, rbx; ret
    Emit([$48, $83, $C4, 40, $5F, $41, $5E, $41, $5D, $41, $5C, $5E, $5B, $C3]);
end;

function TJitAsmWin64.HasVectors: Boolean;
begin
  Result := True;
end;

procedure TJitAsmWin64.VectorRIP(const Opcode: array of Byte; Reg: Integer; At: NativeInt);
begin
  Emit(Opcode);
  Emit([$05 or (Reg shl 3)]);
  D(Cardinal(At - (Offset + 4)));
end;

procedure TJitAsmWin64.VectorLoad(Dst: TJitVector; const Src: TJitOp);
begin
  if Src.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: vector load needs memory');
  Emit([$F3]);
  ModRM(False, [$0F, $6F], Ord(Dst), False, X(Src), False);
end;

procedure TJitAsmWin64.VectorStore(const Dst: TJitOp; Src: TJitVector; Mask: Byte);
begin
  if Dst.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: vector store needs memory');
  Mask := Mask and 15;
  if Mask = 0 then
    Exit;
  var Reg := Ord(Src);
  // Contiguous low fields need no read of the previous vector.
  if Mask = 1 then
  begin
    Emit([$66]);
    ModRM(False, [$0F, $7E], Reg, False, X(Dst), False); // movd m32, src
    Exit;
  end;
  if Mask = 3 then
  begin
    Emit([$66]);
    ModRM(False, [$0F, $D6], Reg, False, X(Dst), False); // movq m64, src
    Exit;
  end;
  if (Mask = 7) and FMixedKeep and (Dst.Disp <= High(Integer) - 12) then
  begin
    // A lower instruction may just have written W. Read only that word
    // so the load can forward from the store without waiting for XYZ.
    var Last := X(Dst);
    Inc(Last.Disp, 12);
    var Map: Byte := $E3;
    if Last.Reg >= 8 then
    begin
      Map := $C3;
      Last.Reg := Last.Reg and 7;
    end;
    Emit([$C4, Map, Byte($79 xor (Reg shl 3))]);
    ModRM(False, [$22], 4, False, Last, False); // vpinsrd xmm4, src, m32, 3
    Emit([3]);
    Reg := 4;
  end
  else if (Mask <> 15) and FBlend then
  begin
    Emit([$F3]);
    ModRM(False, [$0F, $6F], 4, False, X(Dst), False);    // movdqu xmm4, old destination
    Emit([$66]);
    ModRM(False, [$0F, $3A, $0C], 4, False, X64Reg(Reg), False); // blendps xmm4, src, mask
    Emit([Mask]);
    Reg := 4;
  end
  else if Mask <> 15 then
  begin
    if FVectorMaskAt[Mask] = 0 then
    begin
      // Frame-local immutable literals need no scratch integer register.
      // They are skipped in execution and forgotten by every new Enter.
      var Skip := EmitJump;
      Align(16);
      FVectorMaskAt[Mask] := Offset;
      for var K := 0 to 3 do
        if Mask and (1 shl K) <> 0 then
          D($FFFFFFFF)
        else
          D(0);
      PatchJump(Skip, Offset);
    end;
    Emit([$F3]);
    ModRM(False, [$0F, $6F], 4, False, X(Dst), False); // old destination
    VectorRIP([$F3, $0F, $6F], 5, FVectorMaskAt[Mask]);
    Emit([$66, $0F, $DF, $EC]);                      // pandn xmm5,xmm4
    Emit([$66]);
    ModRM(False, [$0F, $6F], 4, False, X64Reg(Ord(Src)), False);
    VectorRIP([$66, $0F, $DB], 4, FVectorMaskAt[Mask]);
    Emit([$66, $0F, $EB, $E5]);                      // por xmm4,xmm5
    Reg := 4;
  end;
  Emit([$F3]);
  ModRM(False, [$0F, $7F], Reg, False, X(Dst), False);
end;

procedure TJitAsmWin64.VectorIndexed(Opcode: Byte; V: TJitVector; Base, Index: TJitReg);
begin
  var BaseReg := X(JReg(Base)).Reg;
  var IndexReg := X(JReg(Index)).Reg;
  if IndexReg = rSP then
    raise EInvalidOpException.Create('JIT: no such index register');
  var Rex: Byte := $40;
  if IndexReg >= 8 then
    Rex := Rex or 2;
  if BaseReg >= 8 then
    Rex := Rex or 1;
  Emit([$F3]);
  if Rex <> $40 then
    Emit([Rex]);
  var Mode: Byte := 0;
  if (BaseReg and 7) = rBP then
    Mode := $40;
  // movdqu with a SIB address; no base RBP/R13 without displacement.
  Emit([$0F, Opcode, Mode or (Ord(V) shl 3) or 4,
    $C0 or ((IndexReg and 7) shl 3) or (BaseReg and 7)]);
  if Mode <> 0 then
    Emit([0]);
end;

procedure TJitAsmWin64.VectorLoadIndexed(Dst: TJitVector; Base, Index: TJitReg);
begin
  VectorIndexed($6F, Dst, Base, Index);
end;

procedure TJitAsmWin64.VectorStoreIndexed(Base, Index: TJitReg; Src: TJitVector);
begin
  VectorIndexed($7F, Src, Base, Index);
end;

procedure TJitAsmWin64.VectorBroadcast(Dst: TJitVector; const Src: TJitOp);
begin
  if not (Src.Kind in [okReg, okMem]) then
    raise EInvalidOpException.Create('JIT: vector broadcast needs a scalar');
  Emit([$66]);
  ModRM(False, [$0F, $6E], Ord(Dst), False, X(Src), False);
  VectorShuffle(Dst, Dst, 0);
end;

procedure TJitAsmWin64.VectorShuffle(Dst, Src: TJitVector; Pattern: Byte);
begin
  Emit([$66]);
  ModRM(False, [$0F, $70], Ord(Dst), False, X64Reg(Ord(Src)), False);
  Emit([Pattern]);
end;

procedure TJitAsmWin64.VectorShufflePair(Dst, Src: TJitVector; Pattern: Byte);
begin
  ModRM(False, [$0F, $C6], Ord(Dst), False, X64Reg(Ord(Src)), False);
  Emit([Pattern]);
end;

procedure TJitAsmWin64.VectorAlu(Op: TJitVectorAlu; Dst, Src: TJitVector);
const
  Codes: array[TJitVectorAlu] of Byte = ($DB, $EB, $EF);
begin
  Emit([$66]);
  ModRM(False, [$0F, Codes[Op]], Ord(Dst), False, X64Reg(Ord(Src)), False);
end;

procedure TJitAsmWin64.VectorMask(Op: TJitVectorMask; Dst: TJitReg; Src: TJitVector);
begin
  var Reg := Ord(Src);
  if Op = jvmSignZero then
  begin
    // Integer tests preserve the raw sign and distinguish subnormals from
    // signed zero, independently of DAZ, FTZ and exception controls.
    VectorRIP([$62, $F2, $7E xor (Reg shl 3), $18, $27], 1, Win64MagnitudeAt); // vptestnmd k1,src,[rip]{1to4}
    Emit([$62, $F2, $7E, $08, $39, $D0 or Byte(Reg)]); // vpmovd2m k2,src
    Emit([$C4, $E3, $F9, $32, $D2, $04]);       // kshiftlw k2,k2,4
    Emit([$C5, $F4, $45, $CA]);                 // korw k1,k1,k2
    var Scalar := FPhys[Dst];
    Emit([$C5, $F8 xor ((Scalar and 8) shl 4), $93, $C1 or ((Scalar and 7) shl 3)]); // kmovw dst,k1
    Exit;
  end;
  if Op = jvmZero then
  begin
    Emit([$66, $0F, $EF, $E4]);                      // pxor xmm4,xmm4
    Emit([$66]);
    ModRM(False, [$0F, $6F], 5, False, X64Reg(Reg), False);
    Emit([$66, $0F, $72, $F5, 1]);                   // pslld xmm5,1 (ignore sign)
    Emit([$66, $0F, $76, $EC]);                      // pcmpeqd xmm5,xmm4
    Reg := 5;
  end;
  ModRM(False, [$0F, $50], FPhys[Dst], False, X64Reg(Reg), False);
end;

procedure TJitAsmWin64.VectorCall(NativeRoutine, ModelRoutine: Pointer; const Context: TJitOp);
begin
  if NativeRoutine = nil then
    raise EInvalidOpException.Create('JIT: no native vector routine');
  Call(NativeRoutine, [Context]);
end;

procedure TJitAsmWin64.VectorCallAt(const NativeRoutine: TJitOp; ModelRoutine: Pointer; const Context: TJitOp);
begin
  CallAt(NativeRoutine, [Context]);
end;

// The regular ABI keeps XMM6..15. The AVX-512 caller's optional
// mixed cache uses XMM6..9 and XMM20..31, with explicit volatile clobbers.
function TJitAsmWin64.VectorKeepCount: Integer;
begin
  if FMixedKeep then
    Result := 16
  else if FBlend then
    Result := 10
  else
    Result := 0;
end;

function TJitAsmWin64.VectorStableKeepCount: Integer;
begin
  if FMixedKeep then
    Result := 4
  else
    Result := VectorKeepCount;
end;

procedure TJitAsmWin64.VectorHighMove(Dst, Src: Integer);
begin
  // EVEX.128.66.0F.W0 VMOVDQA32, register extensions inverted.
  var P0 := Byte(((not Dst and 8) shl 4) or ((not Src and 16) shl 2) or
    ((not Src and 8) shl 2) or (not Dst and 16) or 1);
  Emit([$62, P0, $7D, $08, $6F, Byte($C0 or ((Dst and 7) shl 3) or (Src and 7))]);
end;

procedure TJitAsmWin64.VectorHighStore(const Dst: TJitOp; Src: Integer);
begin
  // VMOVDQU32 with an ordinary full disp32 (not EVEX's scaled disp8).
  var M := X(Dst);
  var P0 := Byte(((not Src and 8) shl 4) or $40 or ((not M.Reg and 8) shl 2) or
    (not Src and 16) or 1);
  Emit([$62, P0, $7E, $08, $7F, Byte($80 or ((Src and 7) shl 3) or (M.Reg and 7))]);
  if (M.Reg and 7) = 4 then
    Emit([$24]); // no index, base RSP/R12
  D(Cardinal(M.Disp));
end;

procedure TJitAsmWin64.VectorKeep(Slot: Integer; Src: TJitVector);
begin
  if FMixedKeep and (Slot >= 4) then
    VectorHighMove(16 + Slot, Ord(Src))
  else
    ModRM(False, [$0F, $28], 6 + Slot, False, X64Reg(Ord(Src)), False); // movaps xmm(6 + slot), src
end;

procedure TJitAsmWin64.VectorTake(Dst: TJitVector; Slot: Integer);
begin
  if FMixedKeep and (Slot >= 4) then
    VectorHighMove(Ord(Dst), 16 + Slot)
  else
    ModRM(False, [$0F, $28], Ord(Dst), False, X64Reg(6 + Slot), False); // movaps dst, xmm(6 + slot)
end;

procedure TJitAsmWin64.VectorStoreKept(const Dst: TJitOp; Slot: Integer);
begin
  if (Dst.Kind <> okMem) or (Slot < 0) or (Slot >= VectorKeepCount) then
    raise EInvalidOpException.Create('JIT: invalid kept vector store');
  if FMixedKeep and (Slot >= 4) then
    VectorHighStore(Dst, 16 + Slot)
  else
  begin
    Emit([$F3]);
    ModRM(False, [$0F, $7F], 6 + Slot, False, X(Dst), False);
  end;
end;

procedure TJitAsmWin64.VectorBlend(Dst, Src: TJitVector; Mask: Byte);
begin
  Emit([$66]);
  ModRM(False, [$0F, $3A, $0C], Ord(Dst), False, X64Reg(Ord(Src)), False); // blendps dst, src, mask
  Emit([Mask and 15]);
end;

function Win64InvokeKeeping(Code: Pointer; A0, A1: NativeUInt): NativeInt;
asm
        .       PARAMS 4
        .       SAVENV XMM6
        .       SAVENV XMM7
        .       SAVENV XMM8
        .       SAVENV XMM9
        .       SAVENV XMM10
        .       SAVENV XMM11
        .       SAVENV XMM12
        .       SAVENV XMM13
        .       SAVENV XMM14
        .       SAVENV XMM15
        mov     rax, rcx
        mov     rcx, rdx
        mov     rdx, r8
        call    rax
end;

function Win64InvokeKeeping4(Code: Pointer; A0, A1: NativeUInt): NativeInt;
asm
  .PARAMS 4
  .SAVENV XMM6
  .SAVENV XMM7
  .SAVENV XMM8
  .SAVENV XMM9
  mov rax, rcx
  mov rcx, rdx
  mov rdx, r8
  call rax
end;

function TJitAsmWin64.InvokeKeeping(Code: Pointer; A0, A1: NativeUInt): NativeInt;
begin
  RequirePublishedEntry(Code);
  if FMixedKeep then
    Result := Win64InvokeKeeping4(Code, A0, A1)
  else
    Result := Win64InvokeKeeping(Code, A0, A1);
end;

{$ENDIF}

{$IF JitSupported and Defined(LINUX)}

{ Linux x64 }

procedure __register_frame(Frame: Pointer); cdecl; external 'libgcc_s.so.1' name '__register_frame';

procedure __deregister_frame(Frame: Pointer); cdecl; external 'libgcc_s.so.1' name '__deregister_frame';

type
  // The System V convention: arguments in RDI, RSI, RDX, RCX, the result in
  // RAX; RBX, RBP, R12..R15 kept by a callee (the fixed roles; R12, which
  // would need a SIB byte as a base, for Extra), RSP 16-aligned at a call.
  // Every function has Enter's frame, so one DWARF frame description at the
  // start of the buffer (a CIE and an FDE, registered with libgcc's unwinder,
  // which the RTL raises exceptions through) covers it.
  TJitAsmSysV64 = class(TJitAsmX64)
  protected
    function Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte; override;
    procedure Release(Base: PByte); override;
    procedure FlushCode(P: PByte; Len: NativeInt); override;
  public
    constructor Create(Size: NativeInt);
    procedure Enter; override;
    procedure Leave(const Value: TJitOp); override;
  end;

const
  SysVCodeStart = 256;
  // The frame description (.eh_frame form) for Enter's frame, from the
  // buffer's first code on: a CIE (code alignment 1, data alignment -8,
  // return address register 16, FDE addresses absolute; at a function's
  // entry the CFA is RSP + 8, the return address at CFA - 8), an FDE for the
  // code (its start and length at offsets 32 and 40: CFA RSP + 64; RBX, RBP,
  // R12..R15 at CFA - 16 .. CFA - 56) and the terminator.
  SysVFrame: array[0..67] of Byte = (
    20, 0, 0, 0, 0, 0, 0, 0, 1, Ord('z'), Ord('R'), 0, 1, $78, 16, 1, 0, $0C, 7, 8, $90, 1, 0, 0,
    36, 0, 0, 0, 28, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    $0E, 64, $83, 2, $86, 3, $8C, 4, $8D, 5, $8E, 6, $8F, 7, 0,
    0, 0, 0, 0);

constructor TJitAsmSysV64.Create(Size: NativeInt);
const
  Phys: array[TJitReg] of Byte = (rBX, rBP, r13, r12, r14, r15, rAX, rCX, rDX, r8, r9, r10, r11, rAX);
begin
  for var R := Low(TJitReg) to High(TJitReg) do
    FPhys[R] := Phys[R];
  FArgs[0] := rDI;
  FArgs[1] := rSI;
  FArgs[2] := rDX;
  FArgs[3] := rCX;
  inherited Create(Size);
end;

function TJitAsmSysV64.Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte;
begin
  // Read, write and execute: blocks are compiled while others run.
  {$WARN SYMBOL_PLATFORM OFF}
  Result := mmap(nil, Size, PROT_READ or PROT_WRITE or PROT_EXEC, MAP_PRIVATE or MAP_ANONYMOUS, -1, 0);
  {$WARN SYMBOL_PLATFORM ON}
  if Result = MAP_FAILED then
    RaiseLastOSError;
  System.Move(SysVFrame, Result^, SizeOf(SysVFrame));
  PUInt64(Result + 32)^ := UInt64(Result + SysVCodeStart);
  PUInt64(Result + 40)^ := UInt64(Size - SysVCodeStart);
  __register_frame(Result);
  CodeStart := SysVCodeStart;
end;

procedure TJitAsmSysV64.Release(Base: PByte);
begin
  __deregister_frame(Base);
  munmap(Base, Size);
end;

procedure TJitAsmSysV64.FlushCode(P: PByte; Len: NativeInt);
begin
  // (x64 keeps the instruction cache coherent.)
end;

procedure TJitAsmSysV64.Enter;
begin
  Emit([$53]);                // push rbx
  Emit([$55]);                // push rbp
  Emit([$41, $54]);           // push r12
  Emit([$41, $55]);           // push r13
  Emit([$41, $56]);           // push r14
  Emit([$41, $57]);           // push r15
  Emit([$48, $83, $EC, 8]);   // sub rsp, 8
  MoveX(jw64, X64Reg(FPhys[jrSelf]), X64Reg(FArgs[0]));
  MoveX(jw64, X64Reg(FPhys[jrCtx]), X64Reg(FArgs[1]));
end;

procedure TJitAsmSysV64.Leave(const Value: TJitOp);
begin
  MoveX(jw64, X64Reg(rAX), X(Value));
  Emit([$48, $83, $C4, 8]);   // add rsp, 8
  Emit([$41, $5F]);           // pop r15
  Emit([$41, $5E]);           // pop r14
  Emit([$41, $5D]);           // pop r13
  Emit([$41, $5C]);           // pop r12
  Emit([$5D]);                // pop rbp
  Emit([$5B]);                // pop rbx
  Emit([$C3]);                // ret
end;

{$ENDIF}

{$IF JitSupported and Defined(ANDROID)}

{ Android ARM64 }

// The RTL's unwinder (LLVM libunwind, linked statically: __register_frame
// takes one FDE) and compiler-rt's __clear_cache (on every Android link).
procedure __register_frame(FDE: Pointer); cdecl; external 'libunwind.a' name '__register_frame';

procedure __deregister_frame(FDE: Pointer); cdecl; external 'libunwind.a' name '__deregister_frame';

procedure __clear_cache(Start, Stop: Pointer); cdecl; external 'libunwind.a' name '__clear_cache';

type
  // Memory from mmap, just above this library's code where it is free (most
  // code then calls its routines with BL); code written is made visible to
  // instruction fetch (__clear_cache); one DWARF frame description at the
  // start of the buffer (a CIE and an FDE) covers it, since every function
  // has Enter's frame.
  TJitAsmAndroid64 = class(TJitAsmA64)
  protected
    function Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte; override;
    procedure Release(Base: PByte); override;
    procedure FlushCode(P: PByte; Len: NativeInt); override;
  end;

const
  A64CodeStart = 256;
  A64FDE = 24;
  // The frame description (.eh_frame form) for Enter's frame: a CIE (code
  // alignment 1, data alignment -8, return address register x30, FDE
  // addresses absolute; the CFA is SP), an FDE for the code (its start and
  // length at offsets 32 and 40: CFA SP + 96; x29, x30, x19..x28 at
  // CFA - 96 .. CFA - 8) and the terminator.
  A64Frame: array[0..83] of Byte = (
    20, 0, 0, 0, 0, 0, 0, 0, 1, Ord('z'), Ord('R'), 0, 1, $78, 30, 1, 0, $0C, 31, 0, 0, 0, 0, 0,
    52, 0, 0, 0, 28, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    $0E, 96, $9D, 12, $9E, 11, $93, 10, $94, 9, $95, 8, $96, 7, $97, 6, $98, 5, $99, 4, $9A, 3,
    $9B, 2, $9C, 1, 0, 0, 0, 0, 0,
    0, 0, 0, 0);

function TJitAsmAndroid64.Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte;
begin
  // Read, write and execute: code is written while other code runs.
  var near := Pointer((NativeUInt(@TJitAsmAndroid64.Allocate) + 32 shl 20) and not NativeUInt($1FFFFF));
  {$WARN SYMBOL_PLATFORM OFF}
  Result := mmap(near, Size, PROT_READ or PROT_WRITE or PROT_EXEC, MAP_PRIVATE or MAP_ANONYMOUS, -1, 0);
  {$WARN SYMBOL_PLATFORM ON}
  if Result = MAP_FAILED then
    RaiseLastOSError;
  System.Move(A64Frame, Result^, SizeOf(A64Frame));
  if FLeaf then
  begin
    // DWARF 5 6.4.2.3: same_value for x19..x30; CFA remains SP+0
    // from the CIE. Apply before registration, with no ordinary frame rules.
    FillChar((Result + 49)^, 31, 0);
    for var R := 19 to 30 do
    begin
      (Result + 49 + (R - 19) * 2)^ := $08;
      (Result + 50 + (R - 19) * 2)^ := R;
    end;
  end;
  PUInt64(Result + 32)^ := UInt64(Result + A64CodeStart);
  PUInt64(Result + 40)^ := UInt64(Size - A64CodeStart);
  __register_frame(Result + A64FDE);
  CodeStart := A64CodeStart;
end;

procedure TJitAsmAndroid64.Release(Base: PByte);
begin
  __deregister_frame(Base + A64FDE);
  munmap(Base, Size);
end;

procedure TJitAsmAndroid64.FlushCode(P: PByte; Len: NativeInt);
begin
  __clear_cache(P, P + Len);
end;

{$ENDIF}

{ The model }

type
  // An operand as the model keeps it (TJitOp's fields).
  TModelOperand = packed record
    Kind, Reg: Byte;
    Disp: Integer;
    Imm: Int64;
  end;

  // The operations (never $CC, Align's filler: the model skips those bytes).
  TModelCode = (mcMove = 1, mcAlu, mcShift, mcSignExtend, mcCompare, mcTest, mcJumpIf, mcJump, mcCall, mcCallAt,
    mcEnter, mcLeave, mcEnterJump, mcJumpIndirect, mcVectorLoad, mcVectorStore,
    mcVectorBroadcast, mcVectorShuffle, mcVectorAlu, mcVectorMask, mcVectorCall, mcShiftVariable, mcLoadIndexedPointer, mcStoreIndexedWord, mcVectorLoadIndexed, mcVectorStoreIndexed, mcVectorShufflePair,
    mcByteSwap32, mcLoadBE16, mcLoadSigned16, mcStoreNative16, mcMultiply32, mcStoreFixed32, mcStoreIndexedByte);

  // One operation: its width, its TJitAlu, TJitShift or TJitCond (Sub), a
  // shift's count or a call's arguments (Count), a jump's target (Target,
  // the jump's field: ModelTarget bytes on), a call's routine.
  TModelOp = packed record
    Code, W, Sub, Count: Byte;
    Target: Integer;
    Routine: Pointer;
    A, B: TModelOperand;
    Args: array[0..3] of TModelOperand;
  end;

  PModelOp = ^TModelOp;

  // TJitAsm's operations kept and run in Pascal (Invoke). Each operation's
  // meaning is written here once: what every backend's instructions must do.
  // The forms some backend lacks raise as they are written (a constant
  // outside a 32-bit one, an 8-bit operation on a register, two memory
  // operands), so that code the model takes runs on every backend. After a
  // call the scratch registers but T0 hold garbage, and no flags are left
  // after a call, an operation or a shift (a jump on them raises).
  TJitAsmModel = class(TJitAsm)
  private
    FLastTest: Boolean;
    function Put(Code: TModelCode; W: TJitWidth): PModelOp;
  protected
    function Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte; override;
    procedure Release(Base: PByte); override;
    procedure FlushCode(P: PByte; Len: NativeInt); override;
    procedure EmitCompare(W: TJitWidth; const A, B: TJitOp); override;
    procedure EmitTest(W: TJitWidth; const A, B: TJitOp); override;
    function EmitJumpIf(Cond: TJitCond): NativeInt; override;
    function EmitJump: NativeInt; override;
    procedure PatchJump(Field, Target: NativeInt); override;
    function JumpTargetOf(Field: NativeInt): NativeInt; override;
    function HasS4: Boolean; override;
  public
    constructor Create(Size: NativeInt);
    function HasVectors: Boolean; override;
    procedure VectorLoad(Dst: TJitVector; const Src: TJitOp); override;
    procedure VectorStore(const Dst: TJitOp; Src: TJitVector; Mask: Byte = 15); override;
    procedure VectorLoadIndexed(Dst: TJitVector; Base, Index: TJitReg); override;
    procedure VectorStoreIndexed(Base, Index: TJitReg; Src: TJitVector); override;
    procedure VectorBroadcast(Dst: TJitVector; const Src: TJitOp); override;
    procedure VectorShuffle(Dst, Src: TJitVector; Pattern: Byte); override;
    procedure VectorShufflePair(Dst, Src: TJitVector; Pattern: Byte); override;
    procedure VectorAlu(Op: TJitVectorAlu; Dst, Src: TJitVector); override;
    procedure VectorMask(Op: TJitVectorMask; Dst: TJitReg; Src: TJitVector); override;
    procedure VectorCall(NativeRoutine, ModelRoutine: Pointer; const Context: TJitOp); override;
    procedure VectorCallAt(const NativeRoutine: TJitOp; ModelRoutine: Pointer; const Context: TJitOp); override;
    procedure Move(W: TJitWidth; const Dst, Src: TJitOp); override;
    procedure LoadIndexedPointer(Dst, Base, Index: TJitReg); override;
    procedure StoreIndexedWord(Base, Index, Src: TJitReg; Disp: Integer); override;
    procedure StoreIndexedByte(Base, Index: TJitReg; Disp: Integer; Value: Byte); override;
    procedure Alu(Op: TJitAlu; W: TJitWidth; const Dst, Src: TJitOp); override;
    procedure LoadSigned16(Dst: TJitReg; const Src: TJitOp); override;
    procedure StoreNative16(const Dest: TJitOp; Src: TJitReg); override;
    procedure ByteSwap32(Reg: TJitReg); override;
    procedure LoadBE16(Dst: TJitReg; const Src: TJitOp; Signed: Boolean); override;
    procedure Multiply32(Dst, Src: TJitReg); override;
    procedure StoreFixed32(const Dst: TJitOp; Src: TJitReg; Fraction: Integer); override;
    procedure Shift(Op: TJitShift; W: TJitWidth; Dst: TJitReg; Count: Integer); override;
    procedure ShiftVariable(Op: TJitShift; W: TJitWidth; Dst: TJitReg); override;
    procedure SignExtend(W: TJitWidth; Dst: TJitReg); override;
    procedure Call(Routine: Pointer; const Args: array of TJitOp); override;
    procedure CallAt(const Routine: TJitOp; const Args: array of TJitOp); override;
    procedure Enter; override;
    procedure Leave(const Value: TJitOp); override;
    procedure EnterJump; override;
    procedure JumpIndirect(const Target: TJitOp); override;
    function Invoke(Code: Pointer; A0, A1, A2, A3: NativeUInt): NativeInt; override;
  end;

const
  ModelTarget = 4;
  // Room's estimates are for instructions; the model's operations are
  // larger.
  ModelRoomScale = 16;
  ModelPoison = UInt64($BAD0BAD0BAD0BAD0);

procedure ModelError(const What: string);
begin
  raise EInvalidOpException.Create('JIT: ' + What + ' (not on every backend)');
end;

function ModelOperand(const Op: TJitOp): TModelOperand;
begin
  Result.Kind := Ord(Op.Kind);
  Result.Reg := Ord(Op.Reg);
  Result.Disp := Op.Disp;
  Result.Imm := Op.Imm;
end;

function ConstantFits(Value: Int64; W: TJitWidth): Boolean;
begin
  // A constant every backend takes in memory or an operation: 8 bits any
  // (its low byte), 32 any 32-bit value, 64 a sign-extended 32-bit one.
  case W of
    jw8:
      Result := True;
    jw32:
      Result := (Value >= -Int64($80000000)) and (Value <= $FFFFFFFF);
  else
    Result := (Value >= -Int64($80000000)) and (Value <= $7FFFFFFF);
  end;
end;

constructor TJitAsmModel.Create(Size: NativeInt);
begin
  inherited Create(Size);
  FRoomScale := ModelRoomScale;
end;

function TJitAsmModel.Allocate(Size: NativeInt; out CodeStart: NativeInt): PByte;
begin
  GetMem(Result, Size);
  CodeStart := 16;
end;

procedure TJitAsmModel.Release(Base: PByte);
begin
  FreeMem(Base);
end;

procedure TJitAsmModel.FlushCode(P: PByte; Len: NativeInt);
begin
end;

function TJitAsmModel.HasS4: Boolean;
begin
  Result := True;
end;

function TJitAsmModel.HasVectors: Boolean;
begin
  Result := True;
end;

procedure TJitAsmModel.VectorLoad(Dst: TJitVector; const Src: TJitOp);
begin
  if Src.Kind <> okMem then
    ModelError('vector load needs memory');
  var P := Put(mcVectorLoad, jw64);
  P.Sub := Ord(Dst);
  P.A := ModelOperand(Src);
end;

procedure TJitAsmModel.VectorStore(const Dst: TJitOp; Src: TJitVector; Mask: Byte);
begin
  if Dst.Kind <> okMem then
    ModelError('vector store needs memory');
  var P := Put(mcVectorStore, jw64);
  P.Sub := Ord(Src);
  P.Count := Mask and 15;
  P.A := ModelOperand(Dst);
end;

procedure TJitAsmModel.VectorLoadIndexed(Dst: TJitVector; Base, Index: TJitReg);
begin
  var P := Put(mcVectorLoadIndexed, jw64);
  P.Sub := Ord(Dst);
  P.Count := Ord(Index);
  P.A := ModelOperand(JReg(Base));
end;

procedure TJitAsmModel.VectorStoreIndexed(Base, Index: TJitReg; Src: TJitVector);
begin
  var P := Put(mcVectorStoreIndexed, jw64);
  P.Sub := Ord(Src);
  P.Count := Ord(Index);
  P.A := ModelOperand(JReg(Base));
end;

procedure TJitAsmModel.VectorBroadcast(Dst: TJitVector; const Src: TJitOp);
begin
  if not (Src.Kind in [okReg, okMem]) then
    ModelError('vector broadcast needs a scalar');
  var P := Put(mcVectorBroadcast, jw32);
  P.Sub := Ord(Dst);
  P.A := ModelOperand(Src);
end;

procedure TJitAsmModel.VectorShuffle(Dst, Src: TJitVector; Pattern: Byte);
begin
  var P := Put(mcVectorShuffle, jw64);
  P.Sub := Ord(Dst);
  P.Count := Pattern;
  P.A := ModelOperand(JImm(Ord(Src)));
end;

procedure TJitAsmModel.VectorShufflePair(Dst, Src: TJitVector; Pattern: Byte);
begin
  var P := Put(mcVectorShufflePair, jw64);
  P.Sub := Ord(Dst);
  P.Count := Pattern;
  P.A := ModelOperand(JImm(Ord(Src)));
end;

procedure TJitAsmModel.VectorAlu(Op: TJitVectorAlu; Dst, Src: TJitVector);
begin
  var P := Put(mcVectorAlu, jw64);
  P.Sub := Ord(Op);
  P.Count := Ord(Dst);
  P.A := ModelOperand(JImm(Ord(Src)));
end;

procedure TJitAsmModel.VectorMask(Op: TJitVectorMask; Dst: TJitReg; Src: TJitVector);
begin
  var P := Put(mcVectorMask, jw32);
  P.Sub := Ord(Op);
  P.Count := Ord(Src);
  P.A := ModelOperand(JReg(Dst));
end;

procedure TJitAsmModel.VectorCall(NativeRoutine, ModelRoutine: Pointer; const Context: TJitOp);
begin
  if ModelRoutine = nil then
    ModelError('no model vector routine');
  var P := Put(mcVectorCall, jw64);
  P.Routine := ModelRoutine;
  P.A := ModelOperand(Context);
end;

procedure TJitAsmModel.VectorCallAt(const NativeRoutine: TJitOp; ModelRoutine: Pointer; const Context: TJitOp);
begin
  VectorCall(nil, ModelRoutine, Context);
end;

function TJitAsmModel.Put(Code: TModelCode; W: TJitWidth): PModelOp;
begin
  Need(SizeOf(TModelOp));
  Result := PModelOp(Here);
  FillChar(Result^, SizeOf(TModelOp), 0);
  Result.Code := Ord(Code);
  Result.W := Ord(W);
  Result.Target := -1;
  Inc(FUsed, SizeOf(TModelOp));
end;

procedure TJitAsmModel.Move(W: TJitWidth; const Dst, Src: TJitOp);
begin
  if Dst.Kind = okReg then
    // (Any source; a constant fills 32 bits for 8 and 32.)

  else if Dst.Kind = okMem then
  begin
    if not (Src.Kind in [okReg, okImm]) then
      ModelError('a move to memory from memory or an address');
    if (Src.Kind = okImm) and not ConstantFits(Src.Imm, W) then
      ModelError('a constant out of range');
  end
  else
    ModelError('a move to a constant or an address');
  var P := Put(mcMove, W);
  P.A := ModelOperand(Dst);
  P.B := ModelOperand(Src);
end;

procedure TJitAsmModel.LoadIndexedPointer(Dst, Base, Index: TJitReg);
begin
  var P := Put(mcLoadIndexedPointer, jw64);
  P.A := ModelOperand(JReg(Dst));
  P.B := ModelOperand(JReg(Base));
  P.Sub := Ord(Index);
end;

procedure TJitAsmModel.StoreIndexedWord(Base, Index, Src: TJitReg; Disp: Integer);
begin
  var P := Put(mcStoreIndexedWord, jw32);
  P.A := ModelOperand(JMem(Base, Disp));
  P.B := ModelOperand(JReg(Src));
  P.Sub := Ord(Index);
end;

procedure TJitAsmModel.StoreIndexedByte(Base, Index: TJitReg; Disp: Integer; Value: Byte);
begin
  var P := Put(mcStoreIndexedByte, jw8);
  P.A := ModelOperand(JMem(Base, Disp));
  P.Sub := Ord(Index);
  P.Count := Value;
end;

procedure TJitAsmModel.Alu(Op: TJitAlu; W: TJitWidth; const Dst, Src: TJitOp);
begin
  if Dst.Kind = okReg then
  begin
    if W = jw8 then
      ModelError('an 8-bit operation on a register');
    if not (Src.Kind in [okReg, okImm, okMem]) then
      ModelError('an operation with an address');
  end
  else if Dst.Kind = okMem then
  begin
    if not (Src.Kind in [okReg, okImm]) then
      ModelError('an operation on memory with memory or an address');
  end
  else
    ModelError('an operation on a constant or an address');
  if (Src.Kind = okImm) and not ConstantFits(Src.Imm, W) then
    ModelError('a constant out of range');
  var P := Put(mcAlu, W);
  P.Sub := Ord(Op);
  P.A := ModelOperand(Dst);
  P.B := ModelOperand(Src);
end;

procedure TJitAsmModel.ByteSwap32(Reg: TJitReg);
begin
  var P := Put(mcByteSwap32, jw32);
  P.A := ModelOperand(JReg(Reg));
end;

procedure TJitAsmModel.LoadSigned16(Dst: TJitReg; const Src: TJitOp);
begin
  var P := Put(mcLoadSigned16, jw32);
  P.A := ModelOperand(JReg(Dst));
  P.B := ModelOperand(Src);
end;

procedure TJitAsmModel.StoreNative16(const Dest: TJitOp; Src: TJitReg);
begin
  var P := Put(mcStoreNative16, jw32);
  P.A := ModelOperand(Dest);
  P.B := ModelOperand(JReg(Src));
end;

procedure TJitAsmModel.LoadBE16(Dst: TJitReg; const Src: TJitOp; Signed: Boolean);
begin
  if Src.Kind <> okMem then
    raise EInvalidOpException.Create('JIT: big-endian word load requires a memory operand');
  var P := Put(mcLoadBE16, jw32);
  P.A := ModelOperand(JReg(Dst));
  P.B := ModelOperand(Src);
  P.Sub := Ord(Signed);
end;

procedure TJitAsmModel.Multiply32(Dst, Src: TJitReg);
begin
  var P := Put(mcMultiply32, jw32);
  P.A := ModelOperand(JReg(Dst));
  P.B := ModelOperand(JReg(Src));
end;

procedure TJitAsmModel.StoreFixed32(const Dst: TJitOp; Src: TJitReg; Fraction: Integer);
begin
  var P := Put(mcStoreFixed32, jw32);
  P.A := ModelOperand(Dst);
  P.B := ModelOperand(JReg(Src));
  P.Count := Fraction;
end;

procedure TJitAsmModel.Shift(Op: TJitShift; W: TJitWidth; Dst: TJitReg; Count: Integer);
begin
  if (Count < 0) or ((W = jw64) and (Count > 63)) or ((W <> jw64) and (Count > 31)) then
    ModelError('a shift count out of range');
  var P := Put(mcShift, W);
  P.Sub := Ord(Op);
  P.Count := Count;
  P.A := ModelOperand(JReg(Dst));
end;

procedure TJitAsmModel.ShiftVariable(Op: TJitShift; W: TJitWidth; Dst: TJitReg);
begin
  var P := Put(mcShiftVariable, W);
  P.Sub := Ord(Op);
  P.A := ModelOperand(JReg(Dst));
end;

procedure TJitAsmModel.SignExtend(W: TJitWidth; Dst: TJitReg);
begin
  var P := Put(mcSignExtend, W);
  P.A := ModelOperand(JReg(Dst));
end;

procedure TJitAsmModel.EmitCompare(W: TJitWidth; const A, B: TJitOp);
begin
  if not (A.Kind in [okReg, okMem]) or not (B.Kind in [okReg, okImm, okMem]) or ((A.Kind = okMem) and (B.Kind = okMem)) then
    ModelError('no such comparison');
  if (B.Kind = okImm) and not ConstantFits(B.Imm, W) then
    ModelError('a constant out of range');
  var P := Put(mcCompare, W);
  P.A := ModelOperand(A);
  P.B := ModelOperand(B);
  FLastTest := False;
end;

procedure TJitAsmModel.EmitTest(W: TJitWidth; const A, B: TJitOp);
begin
  if not (A.Kind in [okReg, okMem]) or not (B.Kind in [okReg, okImm]) then
    ModelError('no such test');
  if (B.Kind = okImm) and not ConstantFits(B.Imm, W) then
    ModelError('a constant out of range');
  var P := Put(mcTest, W);
  P.A := ModelOperand(A);
  P.B := ModelOperand(B);
  FLastTest := True;
end;

function TJitAsmModel.EmitJumpIf(Cond: TJitCond): NativeInt;
begin
  if FLastTest and not (Cond in [jcEq, jcNe]) then
    ModelError('an order after a test');
  Result := Offset + ModelTarget;
  Put(mcJumpIf, jw64).Sub := Ord(Cond);
end;

function TJitAsmModel.EmitJump: NativeInt;
begin
  Result := Offset + ModelTarget;
  Put(mcJump, jw64);
end;

procedure TJitAsmModel.PatchJump(Field, Target: NativeInt);
begin
  PInteger(Base + Field)^ := Integer(Target);
end;

function TJitAsmModel.JumpTargetOf(Field: NativeInt): NativeInt;
begin
  Result := PInteger(Base + Field)^;
end;

procedure TJitAsmModel.Call(Routine: Pointer; const Args: array of TJitOp);
begin
  if Length(Args) > 4 then
    ModelError('more than four arguments');
  var P := Put(mcCall, jw64);
  P.Routine := Routine;
  P.Count := Length(Args);
  for var K := 0 to High(Args) do
    P.Args[K] := ModelOperand(Args[K]);
end;

procedure TJitAsmModel.CallAt(const Routine: TJitOp; const Args: array of TJitOp);
begin
  if Routine.Kind <> okMem then
    ModelError('a call through no memory');
  if Length(Args) > 4 then
    ModelError('more than four arguments');
  var P := Put(mcCallAt, jw64);
  P.A := ModelOperand(Routine);
  P.Count := Length(Args);
  for var K := 0 to High(Args) do
    P.Args[K] := ModelOperand(Args[K]);
end;

procedure TJitAsmModel.Enter;
begin
  Put(mcEnter, jw64);
end;

procedure TJitAsmModel.Leave(const Value: TJitOp);
begin
  Put(mcLeave, jw64).A := ModelOperand(Value);
end;

procedure TJitAsmModel.EnterJump;
begin
  Put(mcEnterJump, jw64);
end;

procedure TJitAsmModel.JumpIndirect(const Target: TJitOp);
begin
  if not (Target.Kind in [okReg, okMem]) then
    ModelError('no such indirect jump');
  Put(mcJumpIndirect, jw64).A := ModelOperand(Target);
end;

function TJitAsmModel.Invoke(Code: Pointer; A0, A1, A2, A3: NativeUInt): NativeInt;
type
  TFn0 = function: NativeUInt;

  TFn1 = function(A: NativeUInt): NativeUInt;

  TFn2 = function(A, B: NativeUInt): NativeUInt;

  TFn3 = function(A, B, C: NativeUInt): NativeUInt;

  TFn4 = function(A, B, C, D: NativeUInt): NativeUInt;
const
  Masks: array[TJitWidth] of UInt64 = ($FF, $FFFFFFFF, UInt64($FFFFFFFFFFFFFFFF));
var
  R: array[TJitReg] of UInt64;
  Vectors: array[TJitVector] of TJitVectorValue;
  // The flags: none, of a comparison or of a test (FlagA the bits tested).
  FlagKind: Integer;
  FlagA, FlagB: UInt64;
  FlagW: TJitWidth;

  function Address(const O: TModelOperand): NativeUInt;
  begin
    Result := NativeUInt(R[TJitReg(O.Reg)] + UInt64(Int64(O.Disp)));
  end;

  function Load(A: NativeUInt; W: TJitWidth): UInt64;
  begin
    case W of
      jw8:
        Result := PByte(A)^;
      jw32:
        Result := PCardinal(A)^;
    else
      Result := PUInt64(A)^;
    end;
  end;

  procedure Store(A: NativeUInt; W: TJitWidth; V: UInt64);
  begin
    case W of
      jw8:
        PByte(A)^ := Byte(V);
      jw32:
        PCardinal(A)^ := Cardinal(V);
    else
      PUInt64(A)^ := V;
    end;
  end;

  function Value(const O: TModelOperand; W: TJitWidth): UInt64;
  begin
    // A source operand, W bits of it (registers whole: the callers mask).
    case TJitOpKind(O.Kind) of
      okReg:
        Result := R[TJitReg(O.Reg)];
      okImm:
        Result := UInt64(O.Imm);
      okMem:
        Result := Load(Address(O), W);
    else
      Result := Address(O);
    end;
  end;

  function Signed(V: UInt64; W: TJitWidth): Int64;
  begin
    case W of
      jw8:
        Result := ShortInt(Byte(V));
      jw32:
        Result := Integer(Cardinal(V));
    else
      Result := Int64(V);
    end;
  end;

  function ToOffset(A: UInt64): NativeInt;
  begin
    Result := NativeInt(A) - NativeInt(Base);
    if (Result < FCodeStart)
      or ((Result >= FUsed) and ((FAuxStart = 0) or (Result < FAuxStart) or (Result >= FAuxUsed))) then
      raise EInvalidOpException.Create('JIT model: a jump out of the code');
  end;

begin
  for var X := Low(TJitReg) to High(TJitReg) do
    R[X] := ModelPoison;
  FillChar(Vectors, SizeOf(Vectors), $BD);
  FlagKind := 0;
  FlagA := 0;
  FlagB := 0;
  FlagW := jw64;
  var PC := ToOffset(UInt64(NativeUInt(Code)));
  while True do
  begin
    if Base[PC] = $CC then
    begin
      Inc(PC);
      Continue;
    end;
    var P := PModelOp(Base + PC);
    var W := TJitWidth(P.W);
    var Next := PC + SizeOf(TModelOp);
    case TModelCode(P.Code) of
      mcMove:
        if TJitOpKind(P.A.Kind) = okReg then
        begin
          var V: UInt64;
          case TJitOpKind(P.B.Kind) of
            okReg:
              V := R[TJitReg(P.B.Reg)] and Masks[W];
            okImm:
              if W = jw64 then
                V := UInt64(P.B.Imm)
              else
                V := UInt64(P.B.Imm) and $FFFFFFFF;
            okMem:
              V := Load(Address(P.B), W);
          else
            V := Address(P.B);
          end;
          R[TJitReg(P.A.Reg)] := V;
        end
        else
          Store(Address(P.A), W, Value(P.B, W));
      mcLoadIndexedPointer:
        R[TJitReg(P.A.Reg)] := Load(NativeUInt(R[TJitReg(P.B.Reg)] + (R[TJitReg(P.Sub)] shl 3)), jw64);
      mcStoreIndexedByte:
        Store(NativeUInt(UInt64(Address(P.A)) + R[TJitReg(P.Sub)]), jw8, P.Count);
      mcStoreIndexedWord:
        Store(NativeUInt(UInt64(Address(P.A)) + (R[TJitReg(P.Sub)] shl 2)), jw32, Value(P.B, jw32));
      mcAlu:
        begin
          var Dst := Value(P.A, W) and Masks[W];
          var Src := Value(P.B, W) and Masks[W];
          case TJitAlu(P.Sub) of
            jaAdd:
              Dst := Dst + Src;
            jaSub:
              Dst := Dst - Src;
            jaAnd:
              Dst := Dst and Src;
            jaOr:
              Dst := Dst or Src;
          else
            Dst := Dst xor Src;
          end;
          Dst := Dst and Masks[W];
          if TJitOpKind(P.A.Kind) = okReg then
            R[TJitReg(P.A.Reg)] := Dst
          else
            Store(Address(P.A), W, Dst);
          FlagKind := 0;
        end;
      mcByteSwap32:
        begin
          var V := Cardinal(Value(P.A, jw32));
          R[TJitReg(P.A.Reg)] := (V shl 24) or (V shr 24) or ((V shl 8) and $FF0000) or ((V shr 8) and $FF00);
        end;
      mcLoadSigned16:
        R[TJitReg(P.A.Reg)] := Cardinal(PSmallInt(Address(P.B))^);
      mcStoreNative16:
        PWord(Address(P.A))^ := Word(Value(P.B, jw32));
      mcLoadBE16:
        begin
          var Ptr := PByte(Address(P.B));
          var V := Word(Ptr^) shl 8 or (Ptr + 1)^;
          if P.Sub <> 0 then
            R[TJitReg(P.A.Reg)] := Cardinal(SmallInt(V))
          else
            R[TJitReg(P.A.Reg)] := V;
        end;
      mcMultiply32:
        begin
          R[TJitReg(P.A.Reg)] := Cardinal(Value(P.A, jw32) * Value(P.B, jw32));
          FlagKind := 0;
        end;
      mcStoreFixed32:
        begin
          PSingle(Address(P.A))^ := Integer(Cardinal(Value(P.B, jw32))) / (Cardinal(1) shl P.Count);
          R[TJitReg(P.B.Reg)] := ModelPoison;
        end;
      mcShift, mcShiftVariable:
        begin
          var X := TJitReg(P.A.Reg);
          var C := P.Count;
          if TModelCode(P.Code) = mcShiftVariable then
            C := Byte(R[jrT1] and (31 + 32 * Ord(W = jw64)));
          if W = jw64 then
            case TJitShift(P.Sub) of
              jsShl:
                R[X] := R[X] shl C;
              jsShr:
                R[X] := R[X] shr C;
            else
              if Int64(R[X]) < 0 then
                R[X] := not ((not R[X]) shr C)
              else
                R[X] := R[X] shr C;
            end
          else
          begin
            var V := Cardinal(R[X]);
            case TJitShift(P.Sub) of
              jsShl:
                V := V shl C;
              jsShr:
                V := V shr C;
            else
              if Integer(V) < 0 then
                V := not ((not V) shr C)
              else
                V := V shr C;
            end;
            R[X] := V;
          end;
          FlagKind := 0;
        end;
      mcSignExtend:
        begin
          var X := TJitReg(P.A.Reg);
          R[X] := UInt64(Signed(R[X], W));
        end;
      mcCompare:
        begin
          FlagA := Value(P.A, W) and Masks[W];
          FlagB := Value(P.B, W) and Masks[W];
          FlagW := W;
          FlagKind := 1;
        end;
      mcTest:
        begin
          FlagA := Value(P.A, W) and Value(P.B, W) and Masks[W];
          FlagKind := 2;
        end;
      mcJumpIf:
        begin
          if FlagKind = 0 then
            raise EInvalidOpException.Create('JIT model: a jump on flags an operation or a call changed');
          var Taken: Boolean;
          if FlagKind = 2 then
            Taken := (FlagA = 0) = (TJitCond(P.Sub) = jcEq)
          else
          begin
            var SA := Signed(FlagA, FlagW);
            var SB := Signed(FlagB, FlagW);
            case TJitCond(P.Sub) of
              jcEq:
                Taken := FlagA = FlagB;
              jcNe:
                Taken := FlagA <> FlagB;
              jcLt:
                Taken := SA < SB;
              jcLe:
                Taken := SA <= SB;
              jcGt:
                Taken := SA > SB;
              jcGe:
                Taken := SA >= SB;
              jcBelow:
                Taken := FlagA < FlagB;
              jcBelowEq:
                Taken := FlagA <= FlagB;
              jcAbove:
                Taken := FlagA > FlagB;
            else
              Taken := FlagA >= FlagB;
            end;
          end;
          if Taken then
            Next := P.Target;
        end;
      mcJump:
        Next := P.Target;
      mcCall, mcCallAt:
        begin
          var Routine: Pointer;
          if TModelCode(P.Code) = mcCall then
            Routine := P.Routine
          else
            Routine := Pointer(NativeUInt(Value(P.A, jw64)));
          var Args: array[0..3] of NativeUInt;
          for var K := 0 to P.Count - 1 do
            Args[K] := NativeUInt(Value(P.Args[K], jw64));
          var Res: NativeUInt;
          case P.Count of
            0:
              Res := TFn0(Routine)();
            1:
              Res := TFn1(Routine)(Args[0]);
            2:
              Res := TFn2(Routine)(Args[0], Args[1]);
            3:
              Res := TFn3(Routine)(Args[0], Args[1], Args[2]);
          else
            Res := TFn4(Routine)(Args[0], Args[1], Args[2], Args[3]);
          end;
          for var X := jrT1 to jrT6 do
            R[X] := ModelPoison;
          R[jrT0] := Res;
          FillChar(Vectors, SizeOf(Vectors), $BD);
          FlagKind := 0;
        end;
      mcVectorLoad:
        begin
          System.Move(Pointer(Address(P.A))^, Vectors[TJitVector(P.Sub)], SizeOf(TJitVectorValue));
          FlagKind := 0;
        end;
      mcVectorStore:
        begin
          for var K := 0 to 3 do
            if P.Count and (1 shl K) <> 0 then
              PCardinal(Address(P.A) + NativeUInt(K * 4))^ := Vectors[TJitVector(P.Sub)].Lane[K];
          FlagKind := 0;
        end;
      mcVectorLoadIndexed:
        begin
          var Addr := NativeUInt(R[TJitReg(P.A.Reg)] + (R[TJitReg(P.Count)] shl 3));
          System.Move(Pointer(Addr)^, Vectors[TJitVector(P.Sub)], SizeOf(TJitVectorValue));
          FlagKind := 0;
        end;
      mcVectorStoreIndexed:
        begin
          var Addr := NativeUInt(R[TJitReg(P.A.Reg)] + (R[TJitReg(P.Count)] shl 3));
          System.Move(Vectors[TJitVector(P.Sub)], Pointer(Addr)^, SizeOf(TJitVectorValue));
          FlagKind := 0;
        end;
      mcVectorBroadcast:
        begin
          var Scalar := Cardinal(Value(P.A, jw32));
          for var K := 0 to 3 do
            Vectors[TJitVector(P.Sub)].Lane[K] := Scalar;
          FlagKind := 0;
        end;
      mcVectorShuffle:
        begin
          var Old := Vectors[TJitVector(P.A.Imm)];
          for var K := 0 to 3 do
            Vectors[TJitVector(P.Sub)].Lane[K] := Old.Lane[(P.Count shr (K * 2)) and 3];
          FlagKind := 0;
        end;
      mcVectorShufflePair:
        begin
          var Left := Vectors[TJitVector(P.Sub)];
          var Right := Vectors[TJitVector(P.A.Imm)];
          for var K := 0 to 1 do
          begin
            Vectors[TJitVector(P.Sub)].Lane[K] := Left.Lane[(P.Count shr (K * 2)) and 3];
            Vectors[TJitVector(P.Sub)].Lane[K + 2] := Right.Lane[(P.Count shr ((K + 2) * 2)) and 3];
          end;
          FlagKind := 0;
        end;
      mcVectorAlu:
        begin
          for var K := 0 to 3 do
          begin
            var Other := Vectors[TJitVector(P.A.Imm)].Lane[K];
            case TJitVectorAlu(P.Sub) of
              jvaAnd:
                Vectors[TJitVector(P.Count)].Lane[K] := Vectors[TJitVector(P.Count)].Lane[K] and Other;
              jvaOr:
                Vectors[TJitVector(P.Count)].Lane[K] := Vectors[TJitVector(P.Count)].Lane[K] or Other;
              jvaXor:
                Vectors[TJitVector(P.Count)].Lane[K] := Vectors[TJitVector(P.Count)].Lane[K] xor Other;
            end;
          end;
          FlagKind := 0;
        end;
      mcVectorMask:
        begin
          var Mask: Cardinal := 0;
          for var K := 0 to 3 do
          begin
            var Lane := Vectors[TJitVector(P.Count)].Lane[K];
            if (TJitVectorMask(P.Sub) = jvmSignZero) and (Lane shr 31 <> 0) then
              Mask := Mask or (Cardinal(1) shl (K + 4));
            if ((TJitVectorMask(P.Sub) = jvmSign) and (Lane shr 31 <> 0))
              or ((TJitVectorMask(P.Sub) in [jvmZero, jvmSignZero]) and (Lane and $7FFFFFFF = 0)) then
              Mask := Mask or (Cardinal(1) shl K);
          end;
          R[TJitReg(P.A.Reg)] := Mask;
          FlagKind := 0;
        end;
      mcVectorCall:
        begin
          var ResultVector: TJitVectorValue;
          FillChar(ResultVector, SizeOf(ResultVector), $BD);
          var Res :=
            TFn4(P.Routine)(NativeUInt(@Vectors[jv0]),
              NativeUInt(@Vectors[jv1]),
              NativeUInt(Value(P.A, jw64)),
              NativeUInt(@ResultVector));
          FillChar(Vectors, SizeOf(Vectors), $BD);
          Vectors[jv0] := ResultVector;
          for var X := jrT1 to jrT6 do
            R[X] := ModelPoison;
          R[jrT0] := Res;
          FlagKind := 0;
        end;
      mcEnter, mcEnterJump:
        begin
          R[jrSelf] := A0;
          R[jrCtx] := A1;
          if TModelCode(P.Code) = mcEnterJump then
          begin
            R[jrT1] := A3;
            Next := ToOffset(A2);
          end;
        end;
      mcLeave:
        Exit(NativeInt(Value(P.A, jw64)));
      mcJumpIndirect:
        Next := ToOffset(Value(P.A, jw64));
    else
      raise EInvalidOpException.Create('JIT model: no operation here');
    end;
    PC := Next;
  end;
end;

function CreateJitModel(Size: NativeInt): TJitAsm;
begin
  Result := TJitAsmModel.Create(Size);
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
procedure TJitAsm.EmitX64Bytes(const Bytes: array of Byte);
begin
  if not (Self is TJitAsmWin64) then
    raise EInvalidOpException.Create('JIT: native x64 instructions require the x64 backend');
  Emit(Bytes);
end;

procedure TJitAsm.EmitX64DWord(Value: Cardinal);
begin
  if not (Self is TJitAsmWin64) then
    raise EInvalidOpException.Create('JIT: native x64 data requires the x64 backend');
  D(Value);
end;

procedure TJitAsm.BranchOnFlags(Cond: TJitCond; L: TJitLabel);
begin
  if not (Self is TJitAsmWin64) then
    raise EInvalidOpException.Create('JIT: native x64 flags require the x64 backend');
  Fix(EmitJumpIf(Cond), L);
end;
{$ENDIF}

function CreateJitAsm(Size: NativeInt; ExtraSaved, MixedKeep: Boolean): TJitAsm;
begin
  {$IF JitSupported}
  try
    {$IF Defined(MSWINDOWS)}
    Result := TJitAsmWin64.Create(Size, False, ExtraSaved, MixedKeep);
    {$ELSEIF Defined(ANDROID)}
    Result := TJitAsmAndroid64.Create(Size);
    {$ELSE}
    Result := TJitAsmSysV64.Create(Size);
    {$ENDIF}
  except
    // No executable memory here (a system that forbids it): the blocks run
    // interpreted.
    on EOSError do
      Result := nil;
  end;
  {$ELSE}
  Result := nil;
  {$ENDIF}
end;

function CreateJitSealableAsm(Size: NativeInt): TJitAsm;
begin
  {$IF JitSupported and Defined(MSWINDOWS)}
  if (Size <= Win64CodeStart) or (Size > High(Cardinal)) then
    raise EArgumentOutOfRangeException.Create('JIT code buffer size');
  try
    Result := TJitAsmWin64.Create(Size, True);
  except
    on EOSError do
      Result := nil;
  end;
  {$ELSE}
  Result := nil;
  {$ENDIF}
end;

function CreateJitLeafAsm(Size: NativeInt; Compact: Boolean): TJitAsm;
begin
  {$IF JitSupported and Defined(MSWINDOWS)}
  if Compact then
  begin
    try
      Result := TJitAsmWin64.Create(Size, False, False, False, True);
    except
      on EOSError do
        Result := nil;
    end;
    Exit;
  end;
  {$ENDIF}
  {$IF JitSupported and Defined(ANDROID)}
  try
    Result := TJitAsmAndroid64.Create(Size, True);
  except
    on EOSError do
      Result := nil;
  end;
  {$ELSE}
  Result := CreateJitAsm(Size);
  {$ENDIF}
end;

end.
