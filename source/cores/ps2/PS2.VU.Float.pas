unit PS2.VU.Float;

// PS2 float arithmetic of the VU upper instructions, one field (PS2FloatMul;
// PS2FloatAdd is the FPU's, in PS2.EE.CPU) or four at once (PS2Mul4,
// PS2Add4) with the same results: products of the 24-bit mantissas (less the
// multiplier's lost bit, PS2MulLosesBit) and sums with the adder's single
// guard bit, both truncated; exponent 0 reads as
// zero, exponent 255 as an ordinary binade; overflow gives the largest value,
// underflow a signed zero. Win64 uses AVX2 when CPU and OS support it:
// guarded normal-range operations can use hardware round-to-zero floats,
// with integer normalization for all other cases. Its SSE2 fallback uses
// doubles (each product and guard-bit sum is exact). Other targets loop over
// the one-field routines.
// Fixed-point conversions use exact SSE2 on Win64; CLIP compares normalized
// integer magnitudes. The scalar interpreter remains an independent reference.
//
// Four-field flags: bit K overflow and bit K + 4 underflow of field K.
{$IFDEF PS2_CHECKED}{$Q+}{$R+}{$ELSE}{$O+}{$Q-}{$R-}{$ENDIF}

{$I ..\..\Core.Definitions.Inc}

interface

uses
  System.Math, PS2.Types, HW.JIT;

type
  TPS2RegisterMath = (vrmAdd, vrmMul);

  // Immutable operands of a scheduled, full-field broadcast arithmetic span.
  TPS2VUMaddTerm = record
    SourceA, SourceB, Destination, Operation: Cardinal;
  end;

  TPS2VUMaddRegion = record
    Count: Integer;
    Terms: array[0..47] of TPS2VUMaddTerm;
  end;

  PPS2VUMaddRegion = ^TPS2VUMaddRegion;

  TPS2VUParallelMulRegion = record
    Count: Integer;
    Kind: Integer; // vector, broadcast, or I (0..2)
    Inputs: Cardinal;
    SourceA, SourceB, Destinations: array[0..3] of Cardinal;
  end;
  PPS2VUParallelMulRegion = ^TPS2VUParallelMulRegion;

  TPS2VUParallelMaddTerm = record
    SourceA, SourceB: Cardinal;
    // A common weight vector and its shuffle; $FFFFFFFF instead denotes
    // four independent scalar byte offsets in the first four entries.
    // A vector pair uses the first term's four full vector offsets
    // and the second term's broadcast indices into those vectors.
    Lanes: array[0..15] of Cardinal;
  end;

  TPS2VUParallelMaddRegion = record
    Count, Groups: Integer;
    Destinations: array[0..3] of Cardinal;
    Terms: array[0..23] of TPS2VUParallelMaddTerm;
    PartialCount, CaptureAt: Integer;
    FirstRemaining: Integer;
    DirectStage, VectorPair: Boolean;
    DirectInputs: Cardinal;
  end;

  PPS2VUParallelMaddRegion = ^TPS2VUParallelMaddRegion;

  TPS2VUWideVF = array[0..3] of TPS2Reg128;
  PPS2VUWideVF = ^TPS2VUWideVF;

const
  // Only the private wave planner may discard unobserved inactive fields.
  PS2VUNumericalDiscardInactive = $10;

type
  TPS2VUWideLoopTerm = packed record
    SourceA, SourceB, Destination: Cardinal;
    Operation, Broadcast, Mask: Cardinal; // Bit 3 negates the addend or product.
    // Repeated lane masks for the first use of unchanged source fields.
    CheckA, CheckB: Cardinal;
  end;
  PPS2VUWideLoopTerm = ^TPS2VUWideLoopTerm;

  TPS2VUWideLoopFlags = packed record
    ZeroMask, SignMask, LastZero, LastSign: Word;
  end;
  PPS2VUWideLoopFlags = ^TPS2VUWideLoopFlags;

  TPS2VUNumericalWave = packed record
    SourceA, SourceB, ACC, Previous: array[0..3] of Cardinal;
    Shuffle: array[0..15] of Cardinal;
    Operation, CheckA, CheckB, Active, LastShift, Common, Present, Merge: Cardinal;
  end;
  PPS2VUNumericalWave = ^TPS2VUNumericalWave;

  TPS2VUNumericalWavePlan = record
    Waves: TArray<TPS2VUNumericalWave>;
    Output: array[0..32] of Integer;
    TermOutput: array[0..47] of Integer;
  end;

  // Inputs 0..37, a zero vector, and 24 groups of four SSA results.
  TPS2VUNumericalScratch = array[0..135] of TPS2Reg128;


  // Stable addresses in the core and its staging area. The matrix and
  // quotient pointers refer to the first two results and first three Qs.
  TPS2VUVertexSources = packed record
    SharedA, SharedB: PPS2Reg128;
    Colors: array[0..1] of PPS2Reg128;
    Scale: PPS2Reg128;
    Coordinates, Projection: array[0..1] of PPS2Reg128;
    Matrix: PPS2Reg128;
    Quotients: PCardinal;
    Add: PPS2Reg128;
  end;
  PPS2VUVertexSources = ^TPS2VUVertexSources;

  TPS2VUParallelMaddStage = record
    Results, Accumulators: array[0..3] of TPS2Reg128;
    ZeroMask, SignMask: Cardinal;
    MAC: array[0..3] of Cardinal;
  end;

  TPS2VULoadedMaddLoad = record
    PairIndex, Reg, Base, Offset: Integer;
  end;
  TPS2VULoadedMaddCommit = record
    PairIndex, Reg: Integer;
  end;
  TPS2VULoadedMaddRegion = record
    Parallel: TPS2VUParallelMaddRegion;
    Inputs: Cardinal;
    PairCount, LoadCount, CommitCount: Integer;
    Loads: array[0..47] of TPS2VULoadedMaddLoad;
    Commits: array[0..95] of TPS2VULoadedMaddCommit;
  end;
  PPS2VULoadedMaddRegion = ^TPS2VULoadedMaddRegion;


// A * B; Flags: 1 overflow, 2 underflow.
function PS2FloatMul(A, B: Cardinal; out Flags: Cardinal): Cardinal;

// R = A * B and R = A + B for four fields.
procedure PS2Mul4(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);

procedure PS2Add4(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);

// Fixed-point conversions, Shift = 0, 4, 12 or 15. ITOF follows the host
// rounding mode just like the reference Single assignment; FTOI truncates
// and saturates. Exponent 255 remains finite and exponent 0 reads as zero.
procedure PS2Itof4(const A: TPS2Reg128; Shift: Integer; out R: TPS2Reg128);

procedure PS2Ftoi4(const A: TPS2Reg128; Shift: Integer; out R: TPS2Reg128);

// Six CLIP comparison bits for A.xyz against abs(B.w), without host floats.
procedure PS2Clip3(const A, B: TPS2Reg128; out Bits: Cardinal);

// Host backend selected at initialization (CPUID and OS vector-state checks).
function PS2VectorAVX2: Boolean;

// Optional exact register ABI for HW.JIT.VectorCall: xmm0/xmm1 inputs,
// xmm0 result, return value = MAC-style underflow/overflow groups (8..15).
// All inputs/rounding modes are supported; the scalar path is unchanged.
function PS2RegisterMathNative(Kind: TPS2RegisterMath): Pointer;

// The same for the host rounding the caller runs under (truncation and
// rounding to nearest have fast paths, others the exact routine at once).
function PS2RegisterMathNativeFor(Kind: TPS2RegisterMath; Mode: TRoundingMode): Pointer;

function PS2RegisterMathModel(Kind: TPS2RegisterMath): Pointer;

// Register ABI as above, Context points to ACC: its value plus or minus the
// separately truncated product. No fused arithmetic; both O/U groups kept.
function PS2RegisterAccNative(Subtract: Boolean; Mode: TRoundingMode): Pointer;

// The cached form takes ACC in xmm2 and does not read Context.
function PS2RegisterAccCachedNative(Subtract: Boolean; Mode: TRoundingMode): Pointer;

// ACC in xmm2; Context points to the current vrmAdd and vrmMul entries.
function PS2PollMaddNative(Mode: TRoundingMode): Pointer;

function PS2SelectMaddRange(VF: PPS2Reg128; Registers: Cardinal; Original: Pointer): Pointer;

function PS2MaddRangeValidMask(VF: PPS2Reg128; Registers: Cardinal; Original: Pointer): Cardinal;

function PS2MaddRangeNative: Pointer;
function PS2MaddRangeCachedNative: Pointer;
function PS2MaddRangeRun(VF, ACC: PPS2Reg128; First, Rest: UInt64): NativeUInt;

function PS2MaddRegionRun(VF, ACC: PPS2Reg128; Plan: PPS2VUMaddRegion; Scratch: PPS2Reg128): NativeUInt;

function PS2PlanParallelMadd(const Mixed: TPS2VUMaddRegion; out Plan: TPS2VUParallelMaddRegion; AllowPartial: Boolean = False): Boolean;
function PS2PlanParallelOutputs(const Mixed: TPS2VUMaddRegion; out Plan: TPS2VUParallelMaddRegion): Boolean;
function PS2PlanParallelMul(const Words: array of Cardinal; out Plan: TPS2VUParallelMulRegion): Boolean;
function PS2MulParallelRegionRun(VF: PPS2Reg128; I: Cardinal; Plan: PPS2VUParallelMulRegion): NativeUInt;

function PS2PlanLoadedMadd(const Words: array of Cardinal; out Plan: TPS2VULoadedMaddRegion): Boolean;

function PS2MaddParallelRegionRun(VF, ACC: PPS2Reg128; Plan: PPS2VUParallelMaddRegion): NativeUInt;
function PS2MaddParallelStageRun(VF: PPS2Reg128; Plan: PPS2VUParallelMaddRegion; var Stage: TPS2VUParallelMaddStage): NativeUInt; overload;
function PS2MaddParallelStageRun(VF: PPS2Reg128; Plan: PPS2VUParallelMaddRegion; var Stage: TPS2VUParallelMaddStage; Inputs: Cardinal; Original: Pointer): NativeUInt; overload;
function PS2WideLoopRun(VF: PPS2VUWideVF; Terms: PPS2VUWideLoopTerm; Count: Integer; var Flags: TPS2VUWideLoopFlags): Boolean;
type
  TPS2VUWideCompactContext = record
    Flags: TPS2VUWideLoopFlags;
    Words: PCardinal;
    ACC: TPS2VUWideVF;
  end;
  PPS2VUWideCompactContext = ^TPS2VUWideCompactContext;
function PS2WideLoopCompact(VF: PPS2VUWideVF; Terms: PPS2VUWideLoopTerm; Count: Integer; var Context: TPS2VUWideCompactContext): Boolean;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}

type
  TPS2VUWideGatherInput = packed record
    Slot, Offset, Stride, Previous, Span: Integer;
  end;
  PPS2VUWideGatherInput = ^TPS2VUWideGatherInput;
  TPS2VUWideGatherContext = record
    Bases: array[0..2] of PByte;
    First, Count: Integer;
  end;
  PPS2VUWideGatherContext = ^TPS2VUWideGatherContext;

  TPS2VUWideFinalTerms = array[0..3] of Integer;
  PPS2VUWideFinalTerms = ^TPS2VUWideFinalTerms;
  TPS2VUWideFinalWord = record
    Current, Prefix: Cardinal;
  end;
  TPS2VUWideFinalWords = array[0..3] of TPS2VUWideFinalWord;

  TPS2VUWideLiveSlots = set of 0..72;
  PPS2VUWideLiveSlots = ^TPS2VUWideLiveSlots;
  TPS2VUWideLivePlan = record
    Plain, Compact: TPS2VUWideLiveSlots;
  end;
  PPS2VUWideLivePlan = ^TPS2VUWideLivePlan;

  TPS2VUWideKernel = class
  private
    FAsm: TJitAsm;
    FPlain, FCompact: PByte;
    FHasGather: Boolean;
  public
    destructor Destroy; override;
    function Run(VF: PPS2VUWideVF; var Context: TPS2VUWideCompactContext;
      Gather: PPS2VUWideGatherContext = nil): Boolean;
  end;

// With FinalTerms, compact Words points to four Current/Prefix pairs.
// A private Live plan observes only its specified output slots on success;
// after refusal its caller must reinitialize the original live inputs.
function PS2CreateWideKernel(Terms: PPS2VUWideLoopTerm; Count: Integer;
  FinalTerms: PPS2VUWideFinalTerms = nil; GatherInputs: PPS2VUWideGatherInput = nil;
  GatherCount: Integer = 0; Live: PPS2VUWideLivePlan = nil): TPS2VUWideKernel;

// Each slot is a VF index, or an index with bit 7 set for a zero slot.
procedure PS2WideLoopInit(VF: PPS2VUWideVF; Registers: PPS2Reg128; Slots: PByte; Count: Integer);


procedure PS2WideLoopGather(VF: PPS2VUWideVF; Inputs: PPS2VUWideGatherInput; Count: Integer;
  Context: PPS2VUWideGatherContext);
{$ENDIF}
function PS2MixedNumericalRun(VF: PPS2Reg128; Terms: PPS2VUWideLoopTerm; Count: Integer; var Flags: TPS2VUWideLoopFlags): Boolean;
function PS2PlanMixedWaves(const Terms: array of TPS2VUWideLoopTerm; out Plan: TPS2VUNumericalWavePlan): Boolean;
function PS2MixedWaveRun(VF: PPS2Reg128; const Plan: TPS2VUNumericalWavePlan; var Flags: TPS2VUWideLoopFlags): Boolean;
function PS2VertexBatchRun(Input: PPS2VUVertexSources; Outputs: PPS2Reg128; PreviousQ: Cardinal): Boolean;
// Four results at a time. Count is a multiple of four; the low byte of each
// word has x in bit 0, the next byte has the architectural MAC lane order.
procedure PS2VertexFlagWords(Values: PPS2Reg128; Flags: PCardinal; Count: Integer);

function PS2RegisterAccModel(Subtract: Boolean): Pointer;

// MIN/MAX use the exact raw-bit PS2FloatKey ordering, never host MINPS/MAXPS.
// Register ABI/model signature is the same as the existing vector routines.
function PS2RegisterSelectNative(Maximum: Boolean): Pointer;

function PS2RegisterSelectModel(Maximum: Boolean): Pointer;

// Register fixed-point conversions (VU specials10h..17h).
function PS2RegisterFixed(Special: Cardinal; out Native, Model, Parameters: Pointer): Boolean;

// Whether the AVX-512 forms of the rounding-to-nearest fast paths are used
// (AVX-512F/DQ/VL and the OS's ZMM state; tests may turn them off).
function PS2VectorAVX512: Boolean;

procedure PS2UseAVX512(Value: Boolean);

implementation

uses
  System.SysUtils, PS2.EE.CPU;

var
  VectorAVX2, VectorAVX512, HostHasAVX512: Boolean;
{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
  VectorFMA: Boolean;
{$ENDIF}

function PS2VectorAVX2: Boolean;
begin
  Result := VectorAVX2;
end;

function PS2VectorAVX512: Boolean;
begin
  Result := VectorAVX512;
end;

procedure PS2UseAVX512(Value: Boolean);
begin
  VectorAVX512 := Value and HostHasAVX512;
end;

function PS2FloatMul(A, B: Cardinal; out Flags: Cardinal): Cardinal;
begin
  Flags := 0;
  if ((A and $7F800000) = 0) or ((B and $7F800000) = 0) then
    Exit((A xor B) and $80000000);
  // Use the double layout explicitly before reading the exponent and mantissa.
  var D: Double := EEFloatIn(A) * EEFloatIn(B);
  var Bits := PUInt64(@D)^;
  var Sign := Cardinal(Bits shr 32) and $80000000;
  var E := Integer((Bits shr 52) and $7FF) - (1023 - 127);
  if E > 255 then
  begin
    Flags := 1;
    Exit(Sign or $7FFFFFFF);
  end;
  if E <= 0 then
  begin
    Flags := 2;
    Exit(Sign);
  end;
  Result := Sign or (Cardinal(E) shl 23) or (Cardinal(Bits shr 29) and $7FFFFF);
  if PS2MulLosesBit(A, B) then
    Dec(Result);
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
const
  ClipPositive: array[0..3] of Cardinal = (1, 4, 16, 0);

procedure PS2Clip3(const A, B: TPS2Reg128; out Bits: Cardinal);
asm
  .NOFRAME
  // A zero-exponent magnitude never passes, even if B is also guest zero.
  mov      eax, [rdx + 12]
  and      eax, $7FFFFFFF
  mov      edx, $007FFFFF
  cmp      eax, edx
  cmovb    eax, edx
  movd     xmm2, eax
  pshufd   xmm2, xmm2, 0
  // Read exactly xyz, without touching A.w or storing before all reads.
  movq     xmm0, [rcx]
  movd     xmm1, [rcx + 8]
  pslldq   xmm1, 8
  por      xmm0, xmm1
  movdqa   xmm1, xmm0
  pslld    xmm1, 1
  psrld    xmm1, 1
  pcmpgtd  xmm1, xmm2
  // The negative bit is twice the positive bit for the same component.
  psrad    xmm0, 31
  movdqu   xmm2, [rip + ClipPositive]
  pand     xmm0, xmm2
  paddd    xmm0, xmm2
  pand     xmm0, xmm1
  pshufd   xmm1, xmm0, $4E
  por      xmm0, xmm1
  pshufd   xmm1, xmm0, $B1
  por      xmm0, xmm1
  movd     eax, xmm0
  mov      [r8], eax
end;
{$ELSE}
procedure PS2Clip3(const A, B: TPS2Reg128; out Bits: Cardinal);
begin
  var Limit := B.UW[3] and $7FFFFFFF;
  if Limit and $7F800000 = 0 then
    Limit := 0;
  var Result: Cardinal := 0;
  for var K := 0 to 2 do
  begin
    var V := A.UW[K];
    if (V and $7F800000) = 0 then
      Continue;
    if (V and $7FFFFFFF) > Limit then
      Result := Result or (Cardinal(1) shl (K * 2 + Integer(V shr 31)));
  end;
  Bits := Result;
end;
{$ENDIF}

{$IFDEF PS2_VU_SSE}

const
  CExpMask: array[0..3] of Cardinal = ($7F800000, $7F800000, $7F800000, $7F800000);
  CAbsMask: array[0..3] of Cardinal = ($7FFFFFFF, $7FFFFFFF, $7FFFFFFF, $7FFFFFFF);
  CSignMask: array[0..3] of Cardinal = ($80000000, $80000000, $80000000, $80000000);
  // 896 << 52: moves a float's exponent (shifted to bits 52..59) to a
  // double's bias.
  CBias: array[0..1] of UInt64 = (UInt64(896) shl 52, UInt64(896) shl 52);
  CAbs64: array[0..1] of UInt64 = ($7FFFFFFFFFFFFFFF, $7FFFFFFFFFFFFFFF);
  // Double exponents: results at or below 896 underflow, above 1151
  // overflow.
  CExpLow: array[0..3] of Integer = (897, 897, 897, 897);
  CExpHigh: array[0..3] of Integer = (1151, 1151, 1151, 1151);
  COne: array[0..3] of Integer = (1, 1, 1, 1);
  C23: array[0..3] of Integer = (23, 23, 23, 23);
  C127: array[0..3] of Integer = (127, 127, 127, 127);
  CMantissa: array[0..3] of Cardinal = ($7FFFFF, $7FFFFF, $7FFFFF, $7FFFFF);
  CHidden: array[0..3] of Cardinal = ($800000, $800000, $800000, $800000);
  CNot3: array[0..3] of Cardinal = ($FFFFFFFC, $FFFFFFFC, $FFFFFFFC, $FFFFFFFC);
  C26: array[0..3] of Integer = (26, 26, 26, 26);
  C255: array[0..3] of Integer = (255, 255, 255, 255);
  C253: array[0..3] of Integer = (253, 253, 253, 253);
  C252: array[0..3] of Integer = (252, 252, 252, 252);
  // Exponent fields (shifted to bits 23..30).
  C96Field: array[0..3] of Cardinal = ($30000000, $30000000, $30000000, $30000000);
  C189Max: array[0..3] of Cardinal = ($5EFFFFFF, $5EFFFFFF, $5EFFFFFF, $5EFFFFFF);
  C252Field: array[0..3] of Cardinal = (252 shl 23, 252 shl 23, 252 shl 23, 252 shl 23);
  C252Max: array[0..3] of Cardinal = ($7E7FFFFF, $7E7FFFFF, $7E7FFFFF, $7E7FFFFF);
  CMaskShift: array[0..3] of Cardinal = ($FFFFFF00, $FFFFFF00, $FFFFFF00, $FFFFFF00);
  // For exponent distance D, (-128 shl D) sar 8 keeps the guard bit:
  // all bits at D=0 or 1, D-1 low bits cleared through D=24, then zero.
  // VPSLLVD also gives zero for counts >= 32, unlike a scalar shift.
  CGuardSeed: array[0..3] of Cardinal = ($FFFFFF80, $FFFFFF80, $FFFFFF80, $FFFFFF80);
  C64Field: array[0..3] of Cardinal = (64 shl 23, 64 shl 23, 64 shl 23, 64 shl 23);
  CProductExpMin: array[0..3] of Cardinal = (191 shl 23, 191 shl 23, 191 shl 23, 191 shl 23);
  CRegisterExpWidth: array[0..3] of Cardinal = (188 shl 23, 188 shl 23, 188 shl 23, 188 shl 23);
  C64: array[0..3] of Integer = (64, 64, 64, 64);
  C254: array[0..3] of Integer = (254, 254, 254, 254);
  C25: array[0..3] of Integer = (25, 25, 25, 25);
  // A mantissa's bits 0..15, and the odd ones among them.
  CLow16: array[0..3] of Cardinal = ($FFFF, $FFFF, $FFFF, $FFFF);
  COddBits: array[0..3] of Cardinal = ($AAAA, $AAAA, $AAAA, $AAAA);
  CShift23: array[0..1] of UInt64 = (23, 23);
  CIntMin: array[0..1] of Double = (-2147483648.0, -2147483648.0);
  CIntMax: array[0..1] of Double = (2147483647.0, 2147483647.0);

type
  TFixedVectorScale = packed record
    Delta, Last, Scale: array[0..3] of Cardinal;
  end;

const
  FixedVectorScale: array[0..3] of TFixedVectorScale = (
    (
      Delta: ($00000000, $00000000, $00000000, $00000000);
      Last: ($4E800000, $4E800000, $4E800000, $4E800000);
      Scale: ($3F800000, $3F800000, $3F800000, $3F800000)
    ),
    (
      Delta: ($02000000, $02000000, $02000000, $02000000);
      Last: ($4C800000, $4C800000, $4C800000, $4C800000);
      Scale: ($3D800000, $3D800000, $3D800000, $3D800000)
    ),
    (
      Delta: ($06000000, $06000000, $06000000, $06000000);
      Last: ($48800000, $48800000, $48800000, $48800000);
      Scale: ($39800000, $39800000, $39800000, $39800000)
    ),
    (
      Delta: ($07800000, $07800000, $07800000, $07800000);
      Last: ($47000000, $47000000, $47000000, $47000000);
      Scale: ($38000000, $38000000, $38000000, $38000000)
    )
  );

// Win64 VectorCall: input and result in xmm0, scale descriptor in rcx.
function FixedToSingle(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vcvtdq2ps xmm0, xmm0
        vmulps  xmm0, xmm0, [rcx + 32]
        XOR     eax, eax
end;

function SingleToFixed(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // Exponent zero reads as zero. At or above 2^31 after scaling, use the
  // signed endpoint without feeding an invalid operand to host conversion.
        vpand   xmm1, xmm0, [rip + CExpMask]
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm2, xmm1, xmm5
        vpcmpgtd xmm1, xmm1, [rcx + 16]
        vpsrad  xmm3, xmm0, 31
        vpxor   xmm3, xmm3, [rip + CAbsMask]
        vpand   xmm3, xmm3, xmm1
        vpor    xmm2, xmm2, xmm1
        vpaddd  xmm0, xmm0, [rcx]
        vpandn  xmm2, xmm2, xmm0
        vcvttps2dq xmm0, xmm2
        vpor    xmm0, xmm0, xmm3
        XOR     eax, eax
end;

procedure PS2Itof4(const A: TPS2Reg128; Shift: Integer; out R: TPS2Reg128);
asm
        .       NOFRAME
  // Integer -> Single rounding commutes with this exact power-of-two scale:
  // all supported results remain normal, including the smallest nonzero one.
        movdqu  xmm0, [rcx]
        cvtdq2ps xmm0, xmm0
        mov     eax, 127
        sub     eax, edx
        SHL     eax, 23
        movd    xmm1, eax
        pshufd  xmm1, xmm1, 0
        mulps   xmm0, xmm1
        movdqu  [r8], xmm0
end;

procedure PS2Ftoi4(const A: TPS2Reg128; Shift: Integer; out R: TPS2Reg128);
asm
        .       NOFRAME
        movdqu  xmm0, [rcx]
        movdqa  xmm1, xmm0
        movdqu  xmm4, [rip + CAbsMask]
        pand    xmm0, xmm4
        movdqu  xmm4, [rip + CSignMask]
        pand    xmm1, xmm4
        pxor    xmm5, xmm5
        movdqa  xmm2, xmm0
        punpckldq xmm2, xmm5
        punpckhdq xmm0, xmm5
        movdqa  xmm3, xmm1
        punpckldq xmm3, xmm5
        punpckhdq xmm1, xmm5
        psllq   xmm2, 29
        psllq   xmm0, 29
        psllq   xmm3, 32
        psllq   xmm1, 32
  // Reconstruct exact finite doubles, including PS2 exponent 255. Scaling
  // changes only the exponent; no approximate host-float conversion is used.
        mov     eax, edx
        add     eax, 896
        SHL     rax, 52
        movq    xmm4, rax
        punpcklqdq xmm4, xmm4
        paddq   xmm2, xmm4
        paddq   xmm0, xmm4
        por     xmm2, xmm3
        por     xmm0, xmm1
        movdqu  xmm1, [rcx]
        movdqu  xmm4, [rip + CExpMask]
        pand    xmm1, xmm4
        pcmpeqd xmm1, xmm5
        movdqa  xmm3, xmm1
        punpckldq xmm3, xmm3
        punpckhdq xmm1, xmm1
        pandn   xmm3, xmm2
        pandn   xmm1, xmm0
        movupd  xmm4, [rip + CIntMin]
        maxpd   xmm3, xmm4
        maxpd   xmm1, xmm4
        movupd  xmm4, [rip + CIntMax]
        minpd   xmm3, xmm4
        minpd   xmm1, xmm4
        cvttpd2dq xmm3, xmm3
        cvttpd2dq xmm1, xmm1
        punpcklqdq xmm3, xmm1
        movdqu  [r8], xmm3
end;

procedure PS2Mul4SSE2(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
var
  ZeroMask: TPS2Reg128;
asm
        .       SAVENV XMM6
        .       SAVENV XMM7
  // RCX = @A, RDX = @B, R8 = @R, R9 = @Flags
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pxor    xmm7, xmm7
  // Zero operands (exponent 0): a signed zero, no flags.
        movdqu  xmm2, [rip + CExpMask]
        movdqa  xmm3, xmm0
        pand    xmm3, xmm2
        pcmpeqd xmm3, xmm7
        movdqa  xmm4, xmm1
        pand    xmm4, xmm2
        pcmpeqd xmm4, xmm7
        por     xmm3, xmm4
        movdqu  ZeroMask, xmm3
  // Sign of the product.
        movdqa  xmm6, xmm0
        pxor    xmm6, xmm1
        movdqu  xmm2, [rip + CSignMask]
        pand    xmm6, xmm2
  // Magnitudes to doubles: (|f| << 29) + (896 << 52).
        movdqu  xmm2, [rip + CAbsMask]
        pand    xmm0, xmm2
        pand    xmm1, xmm2
        movdqu  xmm5, [rip + CBias]
        movdqa  xmm2, xmm0
        punpckldq xmm2, xmm7
        psllq   xmm2, 29
        paddq   xmm2, xmm5              // a0, a1
        punpckhdq xmm0, xmm7
        psllq   xmm0, 29
        paddq   xmm0, xmm5              // a2, a3
        movdqa  xmm3, xmm1
        punpckldq xmm3, xmm7
        psllq   xmm3, 29
        paddq   xmm3, xmm5              // b0, b1
        punpckhdq xmm1, xmm7
        psllq   xmm1, 29
        paddq   xmm1, xmm5              // b2, b3
        mulpd   xmm2, xmm3              // p0, p1 (exact)
        mulpd   xmm0, xmm1              // p2, p3
  // Exponents of the products.
        movdqa  xmm3, xmm2
        psrlq   xmm3, 52
        movdqa  xmm1, xmm0
        psrlq   xmm1, 52
        pshufd  xmm3, xmm3, $08
        pshufd  xmm1, xmm1, $08
        punpcklqdq xmm3, xmm1           // xmm3: exponents
  // Fields: (bits - (896 << 52)) >> 29.
        psubq   xmm2, xmm5
        psrlq   xmm2, 29
        psubq   xmm0, xmm5
        psrlq   xmm0, 29
        pshufd  xmm2, xmm2, $08
        pshufd  xmm0, xmm0, $08
        punpcklqdq xmm2, xmm0           // xmm2: fields
        movdqu  xmm4, [rip + CExpLow]
        pcmpgtd xmm4, xmm3              // xmm4: underflow
        movdqu  xmm1, [rip + CExpHigh]
        pcmpgtd xmm3, xmm1              // xmm3: overflow
  // Magnitude: 7FFFFFFF on overflow, 0 on underflow or a zero operand.
        movdqu  xmm1, [rip + CAbsMask]
        pand    xmm1, xmm3
        movdqa  xmm0, xmm3
        pandn   xmm0, xmm2
        por     xmm1, xmm0
        movdqu  xmm5, ZeroMask
        movdqa  xmm0, xmm4
        por     xmm0, xmm5
        pandn   xmm0, xmm1
        por     xmm0, xmm6
        movdqu  [r8], xmm0
  // Flags where no operand is zero.
        movdqa  xmm0, xmm5
        pandn   xmm0, xmm3              // overflow
        pandn   xmm5, xmm4              // underflow
        movmskps eax, xmm0
        movmskps edx, xmm5
        SHL     edx, 4
        OR      eax, edx
        mov     [r9], eax
end;

procedure PS2Add4SSE2(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
var
  ZeroA, ZeroB, Larger, Smaller, SignL: TPS2Reg128;
asm
        .       SAVENV XMM6
        .       SAVENV XMM7
  // RCX = @A, RDX = @B, R8 = @R, R9 = @Flags
        movdqu  xmm0, [rcx]
        movdqu  xmm1, [rdx]
        pxor    xmm7, xmm7
  // Zero operands (exponent 0).
        movdqu  xmm2, [rip + CExpMask]
        movdqa  xmm3, xmm0
        pand    xmm3, xmm2
        pcmpeqd xmm3, xmm7
        movdqu  ZeroA, xmm3
        movdqa  xmm3, xmm1
        pand    xmm3, xmm2
        pcmpeqd xmm3, xmm7
        movdqu  ZeroB, xmm3
  // L: the larger magnitude (A when equal), M: the other.
        movdqu  xmm2, [rip + CAbsMask]
        movdqa  xmm3, xmm0
        pand    xmm3, xmm2
        movdqa  xmm4, xmm1
        pand    xmm4, xmm2
        pcmpgtd xmm4, xmm3              // |B| > |A|
        movdqa  xmm5, xmm4
        pand    xmm5, xmm1
        movdqa  xmm6, xmm4
        pandn   xmm6, xmm0
        por     xmm5, xmm6              // xmm5: L
        movdqa  xmm6, xmm4
        pand    xmm6, xmm0
        pandn   xmm4, xmm1
        por     xmm6, xmm4              // xmm6: M
        movdqu  Larger, xmm5
        movdqu  xmm2, [rip + CSignMask]
        pand    xmm2, xmm5
        movdqu  SignL, xmm2
  // c = EL - EM - 1: M loses its c lowest mantissa bits (all of it from 24).
        movdqa  xmm0, xmm5
        pslld   xmm0, 1
        psrld   xmm0, 24                // EL
        movdqa  xmm1, xmm6
        pslld   xmm1, 1
        psrld   xmm1, 24                // EM
        psubd   xmm0, xmm1
        movdqu  xmm1, [rip + COne]
        psubd   xmm0, xmm1              // c
        movdqa  xmm2, xmm0
        movdqu  xmm1, [rip + C23]
        pcmpgtd xmm2, xmm1              // xmm2: c > 23 (M' = 0)
        movdqa  xmm1, xmm0
        psrad   xmm1, 31
        pandn   xmm1, xmm0              // max(c, 0)
        movdqu  xmm3, [rip + C127]
        paddd   xmm1, xmm3
        pslld   xmm1, 23
        cvttps2dq xmm1, xmm1            // 2^c (c > 23: masked below)
        pxor    xmm3, xmm3
        psubd   xmm3, xmm1              // -2^c: keeps the bits from c up
        pand    xmm3, xmm6              // M'
        pandn   xmm2, xmm3              // c > 23: 0
        movdqu  Smaller, xmm2
  // L and M' as doubles; a zero M' gives 0.0.
        movdqu  xmm6, [rip + CBias]
  // L0, L1
        movdqu  xmm0, Larger
        movdqu  xmm1, [rip + CAbsMask]
        pand    xmm0, xmm1
        punpckldq xmm0, xmm7
        psllq   xmm0, 29
        paddq   xmm0, xmm6
        movdqu  xmm2, SignL
        punpckldq xmm2, xmm7
        psllq   xmm2, 32
        por     xmm0, xmm2
  // M'0, M'1
        movdqu  xmm3, Smaller
        movdqa  xmm4, xmm3
        pand    xmm4, xmm1
        movdqa  xmm5, xmm4
        pcmpeqd xmm5, xmm7              // M' magnitude zero
        punpckldq xmm4, xmm7
        psllq   xmm4, 29
        paddq   xmm4, xmm6
        punpckldq xmm5, xmm5
        pandn   xmm5, xmm4
        movdqu  xmm2, [rip + CSignMask]
        pand    xmm3, xmm2
        punpckldq xmm3, xmm7
        psllq   xmm3, 32
        por     xmm5, xmm3
        addpd   xmm0, xmm5              // S0, S1 (exact)
  // L2, L3
        movdqu  xmm4, Larger
        pand    xmm4, xmm1
        punpckhdq xmm4, xmm7
        psllq   xmm4, 29
        paddq   xmm4, xmm6
        movdqu  xmm2, SignL
        punpckhdq xmm2, xmm7
        psllq   xmm2, 32
        por     xmm4, xmm2
  // M'2, M'3
        movdqu  xmm3, Smaller
        movdqa  xmm2, xmm3
        pand    xmm2, xmm1
        movdqa  xmm5, xmm2
        pcmpeqd xmm5, xmm7
        punpckhdq xmm2, xmm7
        psllq   xmm2, 29
        paddq   xmm2, xmm6
        punpckhdq xmm5, xmm5
        pandn   xmm5, xmm2
        movdqu  xmm2, [rip + CSignMask]
        pand    xmm3, xmm2
        punpckhdq xmm3, xmm7
        psllq   xmm3, 32
        por     xmm5, xmm3
        addpd   xmm4, xmm5              // S2, S3
  // Magnitudes of the sums.
        movdqu  xmm1, [rip + CAbs64]
        pand    xmm0, xmm1
        pand    xmm4, xmm1
  // Zero sums: +0, no flags.
        movdqa  xmm1, xmm0
        pcmpeqd xmm1, xmm7
        pshufd  xmm2, xmm1, $B1
        pand    xmm1, xmm2
        movdqa  xmm2, xmm4
        pcmpeqd xmm2, xmm7
        pshufd  xmm3, xmm2, $B1
        pand    xmm2, xmm3
        pshufd  xmm1, xmm1, $08
        pshufd  xmm2, xmm2, $08
        punpcklqdq xmm1, xmm2           // xmm1: zero sum
  // Exponents.
        movdqa  xmm2, xmm0
        psrlq   xmm2, 52
        movdqa  xmm3, xmm4
        psrlq   xmm3, 52
        pshufd  xmm2, xmm2, $08
        pshufd  xmm3, xmm3, $08
        punpcklqdq xmm2, xmm3           // xmm2: exponents
  // Fields.
        psubq   xmm0, xmm6
        psrlq   xmm0, 29
        psubq   xmm4, xmm6
        psrlq   xmm4, 29
        pshufd  xmm0, xmm0, $08
        pshufd  xmm4, xmm4, $08
        punpcklqdq xmm0, xmm4           // xmm0: fields
        movdqu  xmm3, [rip + CExpLow]
        pcmpgtd xmm3, xmm2              // xmm3: small (zero sum or underflow)
        movdqu  xmm4, [rip + CExpHigh]
        pcmpgtd xmm2, xmm4              // xmm2: overflow
  // Magnitude: 7FFFFFFF on overflow, 0 when small.
        movdqu  xmm4, [rip + CAbsMask]
        pand    xmm4, xmm2
        movdqa  xmm5, xmm2
        pandn   xmm5, xmm0
        por     xmm4, xmm5
        movdqa  xmm5, xmm3
        pandn   xmm5, xmm4              // xmm5: magnitude
  // L's sign, except for zero sums.
        movdqu  xmm4, SignL
        movdqa  xmm6, xmm1
        pandn   xmm6, xmm4
        por     xmm5, xmm6              // xmm5: result
        pandn   xmm1, xmm3              // xmm1: underflow
        movdqu  Larger, xmm2            // (overflow)
        movdqu  Smaller, xmm1           // (underflow)
  // Zero operands: both -> A and B and sign; only B -> A; only A -> B.
        movdqu  xmm0, ZeroA
        movdqu  xmm3, ZeroB
        movdqu  xmm4, [rcx]
        movdqu  xmm6, [rdx]
        movdqa  xmm7, xmm0
        pand    xmm7, xmm3
        pand    xmm7, xmm4
        pand    xmm7, xmm6
        movdqu  xmm2, [rip + CSignMask]
        pand    xmm7, xmm2              // both zero
        movdqa  xmm4, xmm0
        pandn   xmm4, xmm3
        movdqu  xmm2, [rcx]
        pand    xmm4, xmm2              // only B zero: A
        por     xmm7, xmm4
        movdqa  xmm4, xmm3
        pandn   xmm4, xmm0
        pand    xmm4, xmm6              // only A zero: B
        por     xmm7, xmm4
        por     xmm0, xmm3              // xmm0: a zero operand
        movdqa  xmm4, xmm0
        pandn   xmm4, xmm5
        por     xmm4, xmm7
        movdqu  [r8], xmm4
  // Flags where no operand is zero.
        movdqu  xmm1, Larger
        movdqu  xmm2, Smaller
        movdqa  xmm3, xmm0
        pandn   xmm0, xmm1              // overflow
        pandn   xmm3, xmm2              // underflow
        movmskps eax, xmm0
        movmskps edx, xmm3
        SHL     edx, 4
        OR      eax, edx
        mov     [r9], eax
end;

// AVX2 permits a different integer shift count in every field. Keep the
// PS2 mantissas as integers instead of expanding four fields to doubles.
procedure PS2Mul4AVX2(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
asm
        .       SAVENV XMM6
        .       SAVENV XMM7
        .       SAVENV XMM8
        .       SAVENV XMM9
  // RCX = A, RDX = B, R8 = result, R9 = flags.
        vmovdqu xmm0, [rcx]
        vmovdqu xmm1, [rdx]
        vpxor   xmm9, xmm9, xmm9
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpcmpeqd xmm4, xmm2, xmm9
        vpcmpeqd xmm6, xmm3, xmm9
        vpor    xmm4, xmm4, xmm6                // zero operand
        vpxor   xmm5, xmm0, xmm1
        vpand   xmm5, xmm5, [rip + CSignMask]
        vpand   xmm0, xmm0, [rip + CMantissa]
        vpand   xmm1, xmm1, [rip + CMantissa]
        vpor    xmm0, xmm0, [rip + CHidden]
        vpor    xmm1, xmm1, [rip + CHidden]
        vpmuludq xmm6, xmm0, xmm1            // exact 48-bit products, fields 0,2
        vpsrldq xmm0, xmm0, 4
        vpsrldq xmm1, xmm1, 4
        vpmuludq xmm0, xmm0, xmm1            // fields 1,3
        vpsrlq  xmm7, xmm6, 47
        vpsrlq  xmm1, xmm0, 47                // normalization carry
        vpaddq  xmm8, xmm7, [rip + CShift23]
        vpaddq  xmm9, xmm1, [rip + CShift23]
        vpsrlvq xmm6, xmm6, xmm8
        vpsrlvq xmm0, xmm0, xmm9
        vpsllq  xmm0, xmm0, 32
        vpor    xmm6, xmm6, xmm0                // four normalized mantissas
        vpsllq  xmm1, xmm1, 32
        vpor    xmm7, xmm7, xmm1                // four carries
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]
        vpaddd  xmm2, xmm2, xmm7              // result exponents
        vpand   xmm6, xmm6, [rip + CMantissa]
        vpslld  xmm3, xmm2, 23
        vpor    xmm6, xmm6, xmm3
        vpcmpgtd xmm7, xmm2, [rip + C255]     // overflow
        vmovdqu xmm8, [rip + COne]
        vpcmpgtd xmm8, xmm8, xmm2            // underflow
        vpand   xmm0, xmm7, [rip + CAbsMask]
        vpandn  xmm1, xmm7, xmm6
        vpor    xmm6, xmm0, xmm1                // saturate overflow
        vpor    xmm9, xmm8, xmm4
        vpandn  xmm6, xmm9, xmm6              // underflow/zero operand -> zero
        vpor    xmm6, xmm6, xmm5                // signed, including signed zero
        vpandn  xmm7, xmm4, xmm7
        vpandn  xmm8, xmm4, xmm8              // zero operands do not set flags
        vmovdqu [r8], xmm6
        vmovmskps eax, xmm7
        vmovmskps edx, xmm8
        SHL     edx, 4
        OR      eax, edx
        mov     [r9], eax
        vzeroupper
end;

procedure PS2Add4AVX2(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
asm
        .       SAVENV XMM6
        .       SAVENV XMM7
        .       SAVENV XMM8
        .       SAVENV XMM9
        .       SAVENV XMM10
        vmovdqu xmm0, [rcx]
        vmovdqu xmm1, [rdx]
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpcmpgtd xmm3, xmm3, xmm2            // |B| > |A|
        vpxor   xmm4, xmm0, xmm1
        vpsrad  xmm4, xmm4, 31               // opposite signs
        vpand   xmm5, xmm3, xmm1
        vpandn  xmm6, xmm3, xmm0
        vpor    xmm5, xmm5, xmm6                // larger magnitude first (L)
        vpand   xmm6, xmm3, xmm0
        vpandn  xmm3, xmm3, xmm1
        vpor    xmm6, xmm6, xmm3                // smaller (M)
        vpslld  xmm7, xmm5, 1
        vpsrld  xmm7, xmm7, 24                // EL
        vpslld  xmm8, xmm6, 1
        vpsrld  xmm8, xmm8, 24                // EM
        vpand   xmm9, xmm5, [rip + CSignMask]
        vpand   xmm5, xmm5, [rip + CMantissa]
        vpand   xmm6, xmm6, [rip + CMantissa]
        vpor    xmm5, xmm5, [rip + CHidden]
        vpor    xmm6, xmm6, [rip + CHidden]
        vpslld  xmm5, xmm5, 3
        vpslld  xmm6, xmm6, 3
        vpsubd  xmm8, xmm7, xmm8
        vpsrlvd xmm6, xmm6, xmm8             // shifted-out bits are discarded
        vpand   xmm6, xmm6, [rip + CNot3]      // one guard bit, no sticky bit
        vpaddd  xmm8, xmm5, xmm6
        vpsubd  xmm5, xmm5, xmm6
        vpand   xmm5, xmm5, xmm4
        vpandn  xmm4, xmm4, xmm8
        vpor    xmm5, xmm5, xmm4                // unsigned magnitude of the sum
        vpxor   xmm0, xmm0, xmm0
        vpcmpeqd xmm10, xmm5, xmm0           // exact cancellation
  // Find the leading bit. Integer-to-float conversion can round across a
  // power of two under some host rounding modes: detect and correct it.
  // No rounded mantissa is used in the result.
        vcvtdq2ps xmm6, xmm5
        vpsrld  xmm6, xmm6, 23
        vpsubd  xmm6, xmm6, [rip + C127]
        vmovdqu xmm8, [rip + COne]
        vpsllvd xmm8, xmm8, xmm6
        vpcmpgtd xmm8, xmm8, xmm5
        vpaddd  xmm6, xmm6, xmm8              // subtract one if conversion carried
        vpsubd  xmm6, xmm6, [rip + C26]
        vpaddd  xmm7, xmm7, xmm6              // normalized exponent
        vpsubd  xmm8, xmm0, xmm6
        vpsllvd xmm8, xmm5, xmm8
        vpsrlvd xmm5, xmm5, xmm6
        vpor    xmm5, xmm5, xmm8                // normalize without losing guard bits
        vpsrld  xmm5, xmm5, 3
        vpand   xmm5, xmm5, [rip + CMantissa]
        vpslld  xmm6, xmm7, 23
        vpor    xmm5, xmm5, xmm6
        vpcmpgtd xmm8, xmm7, [rip + C255]     // overflow
        vmovdqu xmm6, [rip + COne]
        vpcmpgtd xmm6, xmm6, xmm7            // small exponent
        vpand   xmm0, xmm8, [rip + CAbsMask]
        vpandn  xmm5, xmm8, xmm5
        vpor    xmm5, xmm5, xmm0
        vpor    xmm0, xmm6, xmm10
        vpandn  xmm5, xmm0, xmm5
        vpandn  xmm0, xmm10, xmm9
        vpor    xmm5, xmm5, xmm0                // cancellation is +0; underflow keeps sign
        vpandn  xmm6, xmm10, xmm6             // cancellation does not underflow
  // Exponent-zero inputs are signed zeros, including their subnormal bits.
  // With only one zero operand, the other operand is returned unchanged.
        vmovdqu xmm0, [rcx]
        vmovdqu xmm1, [rdx]
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm2, xmm2, xmm4            // A zero
        vpcmpeqd xmm3, xmm3, xmm4            // B zero
        vpor    xmm4, xmm2, xmm3               // either zero
        vpand   xmm9, xmm2, xmm3
        vpand   xmm9, xmm9, xmm0
        vpand   xmm9, xmm9, xmm1
        vpand   xmm9, xmm9, [rip + CSignMask]  // both zero
        vpandn  xmm10, xmm3, xmm2
        vpand   xmm10, xmm10, xmm1             // only A zero -> B
        vpandn  xmm2, xmm2, xmm3
        vpand   xmm2, xmm2, xmm0               // only B zero -> A
        vpor    xmm9, xmm9, xmm10
        vpor    xmm9, xmm9, xmm2
        vpandn  xmm5, xmm4, xmm5
        vpor    xmm5, xmm5, xmm9
        vpandn  xmm6, xmm4, xmm6
        vpandn  xmm8, xmm4, xmm8
        vmovdqu [r8], xmm5
        vmovmskps eax, xmm8
        vmovmskps edx, xmm6
        SHL     edx, 4
        OR      eax, edx
        mov     [r9], eax
        vzeroupper
end;

// Common normal-range cases need no integer normalization: hardware
// operations rounded toward zero are exact PS2 operations once the smaller
// addend loses all bits below the PS2 guard bit. Coarse exponent guards
// exclude any possible overflow/underflow; exponent-zero inputs are first
// made signed zeros. Where the host rounds to nearest, the host result is
// corrected as in MulRegistersRN/AddRegistersRN. Other cases and roundings
// use the integer kernels above. These are leaf entries, so no nonvolatile
// vector registers need saving.
procedure PS2Mul4Common(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
asm
        .       NOFRAME
        stmxcsr [rsp + 8]                    // caller-provided Win64 shadow space
        mov     eax, [rsp + 8]
        AND     eax, $6000
        cmp     eax, $6000
        je      @@RZ
  // Rounding to nearest: as MulRegistersRN (FMA3 for the product's error).
        test    eax, eax
        jnz     @@Slow
        cmp     byte ptr[rip + VectorFMA], 0
        je      @@Slow
        vmovdqu xmm0, [rcx]
        vmovdqu xmm1, [rdx]
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpcmpeqd xmm4, xmm2, [rip + C255]
        vpcmpeqd xmm5, xmm3, [rip + C255]
        vpor    xmm4, xmm4, xmm5
        vptest  xmm4, xmm4
        jnz     @@Slow
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm5, xmm2, xmm4
        vpand   xmm4, xmm5, [rip + CAbsMask]
        vpandn  xmm0, xmm4, xmm0
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm4, xmm3, xmm4
        vpor    xmm5, xmm5, xmm4
        vpand   xmm4, xmm4, [rip + CAbsMask]
        vpandn  xmm1, xmm4, xmm1
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]
        vmovdqu xmm3, [rip + C64]
        vpcmpgtd xmm3, xmm3, xmm2
        vpcmpgtd xmm4, xmm2, [rip + C252]
        vpor    xmm3, xmm3, xmm4
        vpandn  xmm5, xmm5, xmm3
        vptest  xmm5, xmm5
        jnz     @@Slow
        vmulps  xmm2, xmm0, xmm1
        vmovaps xmm3, xmm2
        vfmsub231ps xmm3, xmm0, xmm1         // error: A * B - product, exact
        vxorps  xmm4, xmm3, xmm2
        vpsrad  xmm4, xmm4, 31                // error and product of opposite signs
        vpand   xmm5, xmm3, [rip + CAbsMask]
        vpxor   xmm0, xmm0, xmm0
        vpcmpeqd xmm5, xmm5, xmm0
        vpandn  xmm4, xmm5, xmm4              // ... and an error at all
        vpaddd  xmm0, xmm2, xmm4              // one unit toward zero there
        vmovdqu [r8], xmm0
        mov     dword ptr[r9], 0
        vzeroupper
        ret

@@RZ:
        vmovdqu xmm0, [rcx]
        vmovdqu xmm1, [rdx]
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpcmpeqd xmm4, xmm2, [rip + C255]
        vpcmpeqd xmm5, xmm3, [rip + C255]
        vpor    xmm4, xmm4, xmm5
        vptest  xmm4, xmm4
        jnz     @@Slow                          // PS2 exponent 255 is not IEEE NaN/Inf
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm5, xmm2, xmm4
        vpandn  xmm0, xmm5, xmm0
        vmovdqu xmm4, [rcx]
        vpand   xmm4, xmm4, [rip + CSignMask]
        vpor    xmm0, xmm0, xmm4                // A's subnormals -> signed zero
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm4, xmm3, xmm4
        vpor    xmm5, xmm5, xmm4                // either input zero
        vpandn  xmm1, xmm4, xmm1
        vmovdqu xmm4, [rdx]
        vpand   xmm4, xmm4, [rip + CSignMask]
        vpor    xmm1, xmm1, xmm4
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]      // exponent before normalization carry
        vmovdqu xmm3, [rip + COne]
        vpcmpgtd xmm3, xmm3, xmm2
        vpcmpgtd xmm4, xmm2, [rip + C253]
        vpor    xmm3, xmm3, xmm4
        vpandn  xmm5, xmm5, xmm3              // nonzero product outside safe range
        vptest  xmm5, xmm5
        jnz     @@Slow
        vmulps  xmm0, xmm0, xmm1
        vmovdqu [r8], xmm0
        mov     dword ptr[r9], 0
        vzeroupper
        ret

@@Slow:
        jmp     PS2Mul4AVX2
end;

procedure PS2Add4Common(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
asm
        .       NOFRAME
        stmxcsr [rsp + 8]
        mov     eax, [rsp + 8]
        AND     eax, $6000
        cmp     eax, $6000
        je      @@RZ
  // Rounding to nearest: as AddRegistersRN (Fast2Sum for the sum's error).
        test    eax, eax
        jnz     @@Slow
        vmovdqu xmm0, [rcx]
        vmovdqu xmm1, [rdx]
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpmaxsd xmm4, xmm2, xmm3
        vpcmpgtd xmm5, xmm4, [rip + C252]
        vptest  xmm5, xmm5
        jnz     @@Slow
        vmovdqu xmm5, [rip + C64]
        vpcmpgtd xmm5, xmm5, xmm4
        vpxor   xmm4, xmm4, xmm4
        vpmaxsd xmm2, xmm2, xmm3
        vpcmpeqd xmm2, xmm2, xmm4
        vpandn  xmm5, xmm2, xmm5
        vptest  xmm5, xmm5
        jnz     @@Slow
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpcmpeqd xmm2, xmm2, xmm4
        vpand   xmm2, xmm2, [rip + CAbsMask]
        vpandn  xmm0, xmm2, xmm0
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpeqd xmm3, xmm3, xmm4
        vpand   xmm3, xmm3, [rip + CAbsMask]
        vpandn  xmm1, xmm3, xmm1
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpcmpgtd xmm3, xmm3, xmm2
        vpand   xmm2, xmm3, xmm1
        vpandn  xmm4, xmm3, xmm0
        vpor    xmm2, xmm2, xmm4
        vpand   xmm4, xmm3, xmm0
        vpandn  xmm3, xmm3, xmm1
        vpor    xmm3, xmm3, xmm4
        vpslld  xmm0, xmm2, 1
        vpsrld  xmm0, xmm0, 24
        vpslld  xmm1, xmm3, 1
        vpsrld  xmm1, xmm1, 24
        vpsubd  xmm0, xmm0, xmm1
        vpsubd  xmm0, xmm0, [rip + COne]
        vpxor   xmm4, xmm4, xmm4
        vpmaxsd xmm0, xmm0, xmm4
        vmovdqu xmm1, [rip + COne]
        vpsllvd xmm1, xmm1, xmm0
        vpsubd  xmm1, xmm4, xmm1
        vpand   xmm3, xmm3, xmm1
        vpcmpgtd xmm0, xmm0, [rip + C23]
        vpandn  xmm3, xmm0, xmm3
        vaddps  xmm0, xmm2, xmm3              // sum of the larger and the smaller
        vsubps  xmm1, xmm0, xmm2
        vsubps  xmm1, xmm3, xmm1              // error, exact (Fast2Sum)
        vxorps  xmm4, xmm1, xmm0
        vpsrad  xmm4, xmm4, 31
        vpand   xmm5, xmm1, [rip + CAbsMask]
        vpxor   xmm2, xmm2, xmm2
        vpcmpeqd xmm5, xmm5, xmm2
        vpandn  xmm4, xmm5, xmm4
        vpaddd  xmm0, xmm0, xmm4
        vmovdqu [r8], xmm0
        mov     dword ptr[r9], 0
        vzeroupper
        ret

@@RZ:
        vmovdqu xmm0, [rcx]
        vmovdqu xmm1, [rdx]
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpmaxsd xmm4, xmm2, xmm3
        vpcmpgtd xmm5, xmm4, [rip + C253]
        vptest  xmm5, xmm5
        jnz     @@Slow                          // a sum may raise the exponent by one
  // The smallest nonzero cancellation is half an ulp of the larger input.
  // EL >= 25 guarantees it is normal. Two zero inputs are safe too.
        vmovdqu xmm5, [rip + C25]
        vpcmpgtd xmm5, xmm5, xmm4
        vpxor   xmm4, xmm4, xmm4
        vpmaxsd xmm2, xmm2, xmm3
        vpcmpeqd xmm2, xmm2, xmm4
        vpandn  xmm5, xmm2, xmm5
        vptest  xmm5, xmm5
        jnz     @@Slow
  // Sanitize each zero-exponent operand, preserving its sign.
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpcmpeqd xmm2, xmm2, xmm4
        vpandn  xmm0, xmm2, xmm0
        vmovdqu xmm2, [rcx]
        vpand   xmm2, xmm2, [rip + CSignMask]
        vpor    xmm0, xmm0, xmm2
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpeqd xmm3, xmm3, xmm4
        vpandn  xmm1, xmm3, xmm1
        vmovdqu xmm3, [rdx]
        vpand   xmm3, xmm3, [rip + CSignMask]
        vpor    xmm1, xmm1, xmm3
  // L = larger magnitude; M = smaller (A stays L when equal).
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpcmpgtd xmm3, xmm3, xmm2
        vpand   xmm2, xmm3, xmm1
        vpandn  xmm4, xmm3, xmm0
        vpor    xmm2, xmm2, xmm4                // L
        vpand   xmm4, xmm3, xmm0
        vpandn  xmm3, xmm3, xmm1
        vpor    xmm3, xmm3, xmm4                // M
        vpslld  xmm0, xmm2, 1
        vpsrld  xmm0, xmm0, 24
        vpslld  xmm1, xmm3, 1
        vpsrld  xmm1, xmm1, 24
        vpsubd  xmm0, xmm0, xmm1
        vpsubd  xmm0, xmm0, [rip + COne]
        vpxor   xmm4, xmm4, xmm4
        vpmaxsd xmm0, xmm0, xmm4             // max(EL - EM - 1, 0)
        vmovdqu xmm1, [rip + COne]
        vpsllvd xmm1, xmm1, xmm0
        vpsubd  xmm1, xmm4, xmm1              // -2^shift: mask below guard bit
        vpand   xmm3, xmm3, xmm1
        vpcmpgtd xmm0, xmm0, [rip + C23]
        vpandn  xmm3, xmm0, xmm3              // beyond the guard bit -> zero
        vaddps  xmm2, xmm2, xmm3
        vmovdqu [r8], xmm2
        mov     dword ptr[r9], 0
        vzeroupper
        ret

@@Slow:
        jmp     PS2Add4AVX2
end;

function RegisterMulExact(Context: Pointer): NativeUInt; forward;

function RegisterAddExact(Context: Pointer): NativeUInt; forward;

// The register routines' lanes that lose the multiplier's bit (PS2MulLosesBit
// but for the product's range, which the callers check): xmm0 = A, xmm1 = B;
// xmm4 = all ones in those lanes (to add to the truncated product), else 0.
// Only xmm3 and xmm5 change besides.
procedure MulLostBitLanes;
asm
        .       NOFRAME
        vpxor   xmm4, xmm4, xmm4
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Done
        vpxor   xmm3, xmm3, xmm3
        vpand   xmm4, xmm0, [rip + CMantissa]
        vpcmpeqd xmm4, xmm4, xmm3            // A's mantissa 0
        vpand   xmm5, xmm0, [rip + CExpMask]
        vpcmpeqd xmm5, xmm5, xmm3
        vpandn  xmm4, xmm5, xmm4              // ... A not zero
        vpand   xmm5, xmm1, [rip + CExpMask]
        vpcmpeqd xmm5, xmm5, xmm3
        vpandn  xmm4, xmm5, xmm4              // ... B not zero
        vptest  xmm4, xmm4
        jz      @@Done
        vpand   xmm5, xmm1, [rip + CLow16]     // X: B's bits 0..15
        vpslld  xmm3, xmm5, 1
        vpand   xmm3, xmm3, xmm5
        vpslld  xmm3, xmm3, 1                 // where bits 2I and 2I-1 are both set
        vpandn  xmm3, xmm3, xmm5
        vpand   xmm3, xmm3, [rip + COddBits]   // negative digits
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm3, xmm3, xmm5
        vpandn  xmm4, xmm3, xmm4              // ... any

@@Done:
end;

function RegisterMaddExact(Context: Pointer): NativeUInt; forward;

function RegisterMsubExact(Context: Pointer): NativeUInt; forward;

// Shared AVX2 product. R10D selects MUL, MADD or MSUB and RCX holds
// ACC for the latter two. MulLostBitLanes preserves both. A fast product
// has no O/U flags, so pass it straight to ADD after PS2 rounding.
// The slow path combines flags from both operations.
// MulRegisters and AddRegisters where the host rounds toward zero (the
// caller has checked): the fast path's host arithmetic rounds as the PS2's.
function AddRegistersRZ(Context: Pointer): NativeUInt; forward;

function ProductRZ(Context: Pointer): NativeUInt; forward;

function MulRegistersRZ(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        XOR     r10d, r10d
        jmp     ProductRZ
end;

function MaddRegistersRZ(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        mov     r10d, 1
        jmp     ProductRZ
end;

function MsubRegistersRZ(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        mov     r10d, 2
        jmp     ProductRZ
end;

const
  CMulRangeStart: array[0..7] of Cardinal = ($60000000, $60000000, $60000000, $60000000,
    $60000000, $60000000, $60000000, $60000000);
  CMulRangeWidth: array[0..7] of Cardinal = ($5DFFFFFF, $5DFFFFFF, $5DFFFFFF, $5DFFFFFF,
    $5DFFFFFF, $5DFFFFFF, $5DFFFFFF, $5DFFFFFF);

// Test both operands at once, stripping their sign bits by shifting
// left. Signed zeros are allowed; other exponents outside 96..189
// still use the ordinary sum guard and denormal handling.
function MulRegistersRZ512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vinserti128 ymm2, ymm0, xmm1, 1
        vpslld  ymm2, ymm2, 1
        vpsubd  ymm3, ymm2, [rip + CMulRangeStart]
        vptestmd k1, ymm2, ymm2
        vpcmpud k2, ymm3, [rip + CMulRangeWidth], 6
        vptestnmd k4, xmm0, [rip + CMantissa]
        ktestw  k1, k2
        vzeroupper
        jnz     MulRegistersRZ
        vmulps  xmm0, xmm0, xmm1
  // Only a nonzero power of two in A can lose a bit. The low
  // Booth digits reject both signed zeros of B without a mask shift.
        ktestw  k1, k4
        jz      @@Plain
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  xmm3, xmm1, 1
        vpslld  xmm4, xmm1, 2
        vpternlogd xmm3, xmm4, xmm1, $2A
        vptestmd k3, xmm3, [rip + COddBits]
        kandw   k4, k4, k1
        kandw   k4, k4, k3
        vpmovm2d xmm4, k4
        vpaddd  xmm0, xmm0, xmm4
@@Plain:
        XOR     eax, eax
end;

function ProductRZ(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // Zero or exponents 96..189 in both operands guarantee an ordinary
  // product or zero. Check the actual exponent sum outside this range.
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpmaxsd xmm5, xmm2, xmm3
        vmovdqu xmm4, [rip + C96Field]
        vpcmpgtd xmm5, xmm5, [rip + C189Max]
        vpcmpgtd xmm4, xmm4, xmm2
        vpand   xmm2, xmm2, xmm4
        vmovdqu xmm4, [rip + C96Field]
        vpcmpgtd xmm4, xmm4, xmm3
        vpand   xmm3, xmm3, xmm4
        vpor    xmm2, xmm2, xmm3
        vpor    xmm2, xmm2, xmm5
        vptest  xmm2, xmm2
        jz      @@Normal
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpcmpeqd xmm4, xmm2, [rip + C255]
        vpcmpeqd xmm5, xmm3, [rip + C255]
        vpor    xmm4, xmm4, xmm5
        vptest  xmm4, xmm4
        jnz     @@No
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm5, xmm2, xmm4
        vpand   xmm4, xmm5, [rip + CAbsMask]
        vpandn  xmm0, xmm4, xmm0
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm4, xmm3, xmm4
        vpor    xmm5, xmm5, xmm4
        vpand   xmm4, xmm4, [rip + CAbsMask]
        vpandn  xmm1, xmm4, xmm1
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]
        vmovdqu xmm3, [rip + C64]
        vpcmpgtd xmm3, xmm3, xmm2
        vpcmpgtd xmm4, xmm2, [rip + C252]
        vpor    xmm3, xmm3, xmm4
        vpandn  xmm5, xmm5, xmm3
        vptest  xmm5, xmm5
        jnz     @@No

@@Normal:
        vmulps  xmm2, xmm0, xmm1
        cmp     byte ptr[rip + VectorAVX512], 0
        je      @@Legacy
  // The RZ product above still sets host precision. Only the integer
  // loss test uses masks, retaining the nonzero lanes of both inputs.
        vptestnmd k1, xmm0, [rip + CMantissa]
        vptestmd k2, xmm0, [rip + CExpMask]
        vptestmd k3, xmm1, [rip + CExpMask]
        vmovdqa xmm0, xmm2
        kandw   k1, k1, k2
        ktestw  k1, k3
        jz      @@Product
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Product
        vpslld  xmm3, xmm1, 1
        vpslld  xmm4, xmm1, 2
        vpternlogd xmm3, xmm4, xmm1, $2A
        vptestmd k2, xmm3, [rip + COddBits]
        kandw   k1, k1, k3
        kandw   k1, k1, k2
        vpmovm2d xmm4, k1
        vpaddd  xmm0, xmm0, xmm4
        jmp     @@Product

@@Legacy:
        vpxor   xmm3, xmm3, xmm3
        vpand   xmm4, xmm0, [rip + CMantissa]
        vpcmpeqd xmm4, xmm4, xmm3
        vpand   xmm5, xmm0, [rip + CExpMask]
        vptest  xmm4, xmm5
        jnz     @@Lost
        vmovdqa xmm0, xmm2
        jmp     @@Product

@@Lost:
        call    MulLostBitLanes
        vpaddd  xmm0, xmm2, xmm4

@@Product:
        test    r10d, r10d
        jz      @@Mul
        vmovdqa xmm1, xmm0
        cmp     r10d, 2
        jne     @@Add
        vxorps  xmm1, xmm1, [rip + CSignMask]

@@Add:
        vmovdqu xmm0, [rcx]
        jmp     AddRegistersRZ

@@Mul:
        XOR     eax, eax
        ret

@@No:
        cmp     r10d, 1
        je      RegisterMaddExact
        cmp     r10d, 2
        je      RegisterMsubExact
        jmp     RegisterMulExact
end;

function AddRegistersRZ(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // The larger magnitude must be zero or an ordinary value. With an
  // exponent of at least 64 any denormal in the smaller lane is dropped
  // by alignment alone. Leave pairs of denormals to the exact routine.
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpmaxsd xmm4, xmm2, xmm3
        vmovdqu xmm5, [rip + C64Field]
        vpcmpgtd xmm5, xmm5, xmm4
        vptest  xmm4, xmm5
        jnz     @@No
        vpcmpgtd xmm5, xmm4, [rip + C252Max]
        vptest  xmm5, xmm5
        jnz     @@No
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpaddd  xmm4, xmm2, [rip + COne]
        vpaddd  xmm5, xmm3, [rip + COne]
        vpsubusw xmm3, xmm3, xmm4
        vpsubusw xmm2, xmm2, xmm5
        vmovdqu xmm4, [rip + CMaskShift]
        vpsllvd xmm3, xmm4, xmm3
        vpsllvd xmm2, xmm4, xmm2
        vpsrad  xmm3, xmm3, 8
        vpsrad  xmm2, xmm2, 8
        vpand   xmm0, xmm0, xmm3
        vpand   xmm3, xmm1, xmm2
        vaddps  xmm0, xmm0, xmm3
        XOR     eax, eax
        ret

@@No:
        jmp     RegisterAddExact
end;

function AddGuardRZ512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // The larger magnitude must be zero or an ordinary value. With an
  // exponent of at least 64 any denormal in the smaller lane is dropped
  // by alignment alone. Leave pairs of denormals to the exact routine.
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpmaxud xmm4, xmm2, xmm3
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpcmpud k1, xmm4, [rip + C64Field], 1
        vpcmpud k2, xmm4, [rip + C252Max], 6
        vptestmd k3, xmm4, xmm4
        korw    k1, k1, k2
        ktestw  k1, k3
        jnz     @@No
        vpsubusw xmm5, xmm3, xmm2
        vpsubusw xmm2, xmm2, xmm3
        vmovdqu xmm4, [rip + CGuardSeed]
        vpsllvd xmm3, xmm4, xmm5
        vpsllvd xmm2, xmm4, xmm2
        vpsrad  xmm3, xmm3, 8
        vpsrad  xmm2, xmm2, 8
        vpand   xmm0, xmm0, xmm3
        vpand   xmm3, xmm1, xmm2
        vaddps  xmm0, xmm0, xmm3
        XOR     eax, eax
        ret

@@No:
        jmp     RegisterAddExact
end;

// The fallback calls the same product and sum as the two-instruction
// sequence. ACC arrives in xmm2; Context points to the add/mul table.
function PollMaddSeparate(Context: Pointer): NativeUInt;
asm
        .       PARAMS 4
        .       PUSHNV RBX
        .       SAVENV XMM6
        mov     rbx, rcx
        vmovdqa xmm6, xmm2
        xor     ecx, ecx
        call    qword ptr [rbx + 8]
        vmovdqa xmm1, xmm0
        vmovdqa xmm0, xmm6
        mov     rdx, [rbx]
        mov     ebx, eax
        xor     ecx, ecx
        call    rdx
        or      eax, ebx
end;

const
  CMaddStart: array[0..15] of Cardinal = ($60000000, $60000000, $60000000, $60000000,
    $60000000, $60000000, $60000000, $60000000, $40000000, $40000000, $40000000, $40000000, 0, 0, 0, 0);
  CMaddWidth: array[0..15] of Cardinal = ($5DFFFFFF, $5DFFFFFF, $5DFFFFFF, $5DFFFFFF,
    $5DFFFFFF, $5DFFFFFF, $5DFFFFFF, $5DFFFFFF, $BCFFFFFF, $BCFFFFFF, $BCFFFFFF, $BCFFFFFF, 0, 0, 0, 0);

// For nonzero factors, exponents 96..189 give a product exponent
// in 65..252. Check ACC alongside them before either operation.
function PollMaddRZ(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vinserti128 ymm5, ymm0, xmm1, 1
        vinserti32x4 zmm5, zmm5, xmm2, 2
        vpslld  zmm5, zmm5, 1
        vpsubd  zmm3, zmm5, [rip + CMaddStart]
        vptestmd k1, zmm5, zmm5
        vpcmpud k2, zmm3, [rip + CMaddWidth], 6
        vptestnmd k4, xmm0, [rip + CMantissa]
        ktestw  k1, k2
        vzeroupper
        jnz     PollMaddSeparate
        vmulps  xmm5, xmm0, xmm1
  // Only a nonzero power of two in A can lose a bit. The low
  // Booth digits reject both signed zeros of B without a mask shift.
        ktestw  k1, k4
        jz      @@Plain
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  xmm3, xmm1, 1
        vpslld  xmm4, xmm1, 2
        vpternlogd xmm3, xmm4, xmm1, $2A
        vptestmd k3, xmm3, [rip + COddBits]
        kandw   k4, k4, k1
        kandw   k4, k4, k3
        vpmovm2d xmm4, k4
        vpaddd  xmm5, xmm5, xmm4
@@Plain:
  // The low four bits of k1 mark nonzero lanes of the first factor.
  // Where it and ACC never overlap, every addition has a zero operand.
  // Still add to preserve the sign when both operands are zero.
        vptestmd k5, xmm2, [rip + CExpMask]
        ktestw  k5, k1
        jnz     @@Align
        vaddps  xmm0, xmm2, xmm5
        XOR     eax, eax
        ret
@@Align:
        vpslld  xmm3, xmm5, 1
        vpslld  xmm4, xmm2, 1
        vpsrld  xmm3, xmm3, 24
        vpsrld  xmm4, xmm4, 24
        vpsubusw xmm0, xmm3, xmm4
        vpsubusw xmm1, xmm4, xmm3
        vmovdqu xmm4, [rip + CGuardSeed]
        vpsllvd xmm0, xmm4, xmm0
        vpsllvd xmm1, xmm4, xmm1
        vpsrad  xmm0, xmm0, 8
        vpsrad  xmm1, xmm1, 8
        vpand   xmm0, xmm0, xmm2
        vpand   xmm1, xmm1, xmm5
        vaddps  xmm0, xmm0, xmm1
        xor     eax, eax
end;

// MulRegistersRZ and AddRegistersRZ where the host rounds to nearest: the
// host result, then one unit toward zero where it was rounded away from
// zero, is the truncated result. Exponents are kept where every value
// involved is normal and finite whatever FTZ/DAZ say (the rest: the exact
// routines). The product's error is exact by FMA (MulRegistersRN needs the
// host's FMA3), the sum's by Fast2Sum (the larger magnitude first).
function AddRegistersRN(Context: Pointer): NativeUInt; forward;

function ProductRN(Context: Pointer): NativeUInt; forward;

function MulRegistersRN(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        XOR     r10d, r10d
        jmp     ProductRN
end;

function MaddRegistersRN(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        mov     r10d, 1
        jmp     ProductRN
end;

function MsubRegistersRN(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        mov     r10d, 2
        jmp     ProductRN
end;

function ProductRN(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // Most transformation coefficients have exponents in [96,189].
  // Their product before normalization has exponent [65,251], so
  // the residual is exact. Accept signed zero too, but never let
  // a denormal reach the host multiplier, even paired with zero.
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpmaxsd xmm5, xmm2, xmm3
        vmovdqu xmm4, [rip + C96Field]
        vpcmpgtd xmm5, xmm5, [rip + C189Max]
        vpcmpgtd xmm4, xmm4, xmm2
        vpand   xmm2, xmm2, xmm4
        vmovdqu xmm4, [rip + C96Field]
        vpcmpgtd xmm4, xmm4, xmm3
        vpand   xmm3, xmm3, xmm4
        vpor    xmm2, xmm2, xmm3
        vpor    xmm2, xmm2, xmm5
        vptest  xmm2, xmm2
        jz      @@Normal
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpcmpeqd xmm4, xmm2, [rip + C255]
        vpcmpeqd xmm5, xmm3, [rip + C255]
        vpor    xmm4, xmm4, xmm5
        vptest  xmm4, xmm4
        jnz     @@No
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm5, xmm2, xmm4
        vpand   xmm4, xmm5, [rip + CAbsMask]
        vpandn  xmm0, xmm4, xmm0
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm4, xmm3, xmm4
        vpor    xmm5, xmm5, xmm4
        vpand   xmm4, xmm4, [rip + CAbsMask]
        vpandn  xmm1, xmm4, xmm1
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]
        vmovdqu xmm3, [rip + C64]
        vpcmpgtd xmm3, xmm3, xmm2
        vpcmpgtd xmm4, xmm2, [rip + C252]
        vpor    xmm3, xmm3, xmm4
        vpandn  xmm5, xmm5, xmm3
        vptest  xmm5, xmm5
        jnz     @@No

@@Normal:
        vmulps  xmm2, xmm0, xmm1
        vmovaps xmm3, xmm2
        vfmsub231ps xmm3, xmm0, xmm1         // error: A * B - product, exact
        vandps  xmm4, xmm2, [rip + CSignMask]
        vxorps  xmm4, xmm3, xmm4
  // The exponent guard leaves every nonzero residual normal, even
  // with FTZ/DAZ. Compare after applying the product sign: both signed
  // zeros compare equal and only a nonzero opposite sign subtracts 1.
        vpxor   xmm3, xmm3, xmm3
        vcmpps  xmm4, xmm4, xmm3, 1
        vpaddd  xmm2, xmm2, xmm4              // one unit toward zero there
  // A lane of A with mantissa 0 may lose the multiplier's bit.
        vpand   xmm4, xmm0, [rip + CMantissa]
        vpcmpeqd xmm4, xmm4, xmm3
        vpand   xmm5, xmm0, [rip + CExpMask]
        vptest  xmm4, xmm5
        jnz     @@Lost
        vmovdqa xmm0, xmm2
        jmp     @@Product

@@Lost:
        call    MulLostBitLanes
        vpaddd  xmm0, xmm2, xmm4

@@Product:
        test    r10d, r10d
        jz      @@Mul
        vmovdqa xmm1, xmm0
        cmp     r10d, 2
        jne     @@Add
        vxorps  xmm1, xmm1, [rip + CSignMask]

@@Add:
        vmovdqu xmm0, [rcx]
        jmp     AddRegistersRN

@@Mul:
        XOR     eax, eax
        vzeroupper
        ret

@@No:
        vzeroupper
        cmp     r10d, 1
        je      RegisterMaddExact
        cmp     r10d, 2
        je      RegisterMsubExact
        jmp     RegisterMulExact
end;

function AddRegistersRN(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // The larger magnitude must be zero or an ordinary value. With an
  // exponent of at least 64 any denormal in the smaller lane is dropped
  // by alignment alone. Leave pairs of denormals to the exact routine.
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpmaxsd xmm4, xmm2, xmm3
        vmovdqu xmm5, [rip + C64Field]
        vpcmpgtd xmm5, xmm5, xmm4
        vptest  xmm4, xmm5
        jnz     @@No
        vpsrld  xmm4, xmm4, 23
        vpcmpgtd xmm5, xmm4, [rip + C252]
        vptest  xmm5, xmm5
        jnz     @@No
        vpcmpgtd xmm5, xmm3, xmm2
        vpminsd xmm2, xmm2, xmm3
        vpsrld  xmm2, xmm2, 23
        vpsubd  xmm2, xmm4, xmm2
        vpsubusw xmm2, xmm2, [rip + COne]
        vblendvps xmm3, xmm1, xmm0, xmm5
        vblendvps xmm0, xmm0, xmm1, xmm5
        vpcmpeqd xmm1, xmm1, xmm1
        vpsllvd xmm1, xmm1, xmm2
        vpcmpgtd xmm2, xmm2, [rip + C23]
        vpand   xmm3, xmm3, xmm1
        vpandn  xmm3, xmm2, xmm3
  // Fast2Sum: (sum - large) is exact. Compare it directly with
  // small in the direction of large, avoiding a second subtraction.
  // Cancellation is exact and the two signed zeros compare equal.
        vaddps  xmm2, xmm0, xmm3
        vandps  xmm4, xmm0, [rip + CSignMask]
        vsubps  xmm1, xmm2, xmm0
        vxorps  xmm3, xmm3, xmm4
        vxorps  xmm1, xmm1, xmm4
        vcmpps  xmm4, xmm3, xmm1, 1
        vpaddd  xmm0, xmm2, xmm4
        XOR     eax, eax
        vzeroupper
        ret

@@No:
        vzeroupper
        jmp     RegisterAddExact
end;
// MulRegistersRN and AddRegistersRN with AVX-512 (both still for a host
// rounding to nearest): the same fast-path tests, then the operation rounds
// toward zero itself (embedded rounding) rather than correcting the host's
// result; blends and three-input logic for the operand selection.

function MulRegistersRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // vmulps zmm5, zmm0, zmm1, {rz-sae}. Keep both raw operands for
  // the exact fallback. A zero exponent needs only the product sign.
        db      $62, $F1, $7C, $78, $59, $E9
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpmaxud xmm4, xmm2, xmm3
        vpcmpud k1, xmm4, [rip + CExpMask], 0  // an exponent 255
        vpminud xmm4, xmm2, xmm3
        vptestmd k2, xmm4, xmm4               // both inputs nonzero
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + CProductExpMin]
        vpcmpud k3, xmm2, [rip + CRegisterExpWidth], 6
        vptestnmd k4, xmm0, [rip + CMantissa]
        kandw   k3, k3, k2
        kortestw k1, k3
        jnz     @@No
        vpmovm2d xmm4, k2
        vpternlogd xmm5, xmm4, [rip + CSignMask], $E0
        vmovdqa xmm0, xmm5
        kandw   k1, k4, k2
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
        XOR     eax, eax
        vzeroupper
        ret

@@Lost:
  // (MulLostBitLanes with mask registers; the range is checked above.)
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
  // Negative Booth digits: odd bits of B except where both preceding
  // bits are set. The two shifts are independent of each other.
        vpslld  xmm3, xmm1, 1
        vpslld  xmm4, xmm1, 2
        vpternlogd xmm3, xmm4, xmm1, $2A
        vptestmd k2, xmm3, [rip + COddBits]
        kandw   k1, k1, k2
        vpmovm2d xmm4, k1
        vpaddd  xmm0, xmm0, xmm4
        XOR     eax, eax
        vzeroupper
        ret

@@No:
        vzeroupper
        jmp     RegisterMulExact
end;

function AddRegistersRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpmaxud xmm4, xmm2, xmm3
        vptestmd k2, xmm4, xmm4              // zero in both is allowed
        vpsubd  xmm4, xmm4, [rip + C64Field]
        vpcmpud k1, xmm4, [rip + CRegisterExpWidth], 6
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@No
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm4, xmm2, xmm5            // exponent 0: zero, its sign kept
        vpternlogd xmm0, xmm4, [rip + CSignMask], $B0
        vpcmpeqd xmm4, xmm3, xmm5
        vpternlogd xmm1, xmm4, [rip + CSignMask], $B0
  // Different exponents order the magnitudes. Equal ones do not shift
  // either operand, so their order does not affect the guard-bit sum.
        vpcmpud k1, xmm3, xmm2, 6
  // vblendmps xmm4{k1}, xmm0, xmm1 (L); xmm0{k1}, xmm1, xmm0 (S).
        db      $62, $F2, $7D, $09, $65, $E1
        db      $62, $F2, $75, $09, $65, $C0
        vpsubd  xmm2, xmm2, xmm3
        vpabsd  xmm2, xmm2
        vpsrld  xmm1, xmm2, 23
        vmovdqu xmm3, [rip + CGuardSeed]
        vpsllvd xmm3, xmm3, xmm1
        vpsrad  xmm3, xmm3, 8
        vpand   xmm0, xmm0, xmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        XOR     eax, eax
        vzeroupper
        ret

@@No:
        vzeroupper
        jmp     RegisterAddExact
end;

const
  C253Field: array[0..3] of Cardinal = ($7E800000, $7E800000, $7E800000, $7E800000);

// Retain the incoming ACC across the exact product call, and its O/U
// groups across the exact addition. Zero operands may be sanitized.
function RegisterMaddExactCached(Context: Pointer): NativeUInt;
asm
        .       PARAMS 1
        .       PUSHNV RBX
        .       SAVENV XMM6
        vmovdqa xmm6, xmm2
        call    RegisterMulExact
        mov     ebx, eax
        vmovdqa xmm1, xmm0
        vmovdqa xmm0, xmm6
        call    RegisterAddExact
        OR      eax, ebx
end;

function RegisterMaddExact(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vmovdqu xmm2, [rcx]
        jmp     RegisterMaddExactCached
end;

function MaddRegistersCachedRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // xmm2 is the exact live ACC. The product uses xmm2 itself.
        vmovdqa32 xmm16, xmm2
  // vmulps zmm5, zmm0, zmm1, {rz-sae}. Keep both raw operands for
  // the exact fallback. A zero exponent needs only the product sign.
        db      $62, $F1, $7C, $78, $59, $E9
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpmaxud xmm4, xmm2, xmm3
        vpcmpud k1, xmm4, [rip + CExpMask], 0  // an exponent 255
        vpminud xmm4, xmm2, xmm3
        vptestmd k2, xmm4, xmm4               // both inputs nonzero
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + CProductExpMin]
        vpcmpud k3, xmm2, [rip + CRegisterExpWidth], 6
        vptestnmd k4, xmm0, [rip + CMantissa]
        kandw   k3, k3, k2
        kortestw k1, k3
        jnz     @@No
        vpmovm2d xmm4, k2
        vpternlogd xmm5, xmm4, [rip + CSignMask], $E0
        vmovdqa xmm0, xmm5
        kandw   k1, k4, k2
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
        jmp     @@Add

@@Lost:
  // (MulLostBitLanes with mask registers; the range is checked above.)
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
  // Negative Booth digits: odd bits of B except where both preceding
  // bits are set. The two shifts are independent of each other.
        vpslld  xmm3, xmm1, 1
        vpslld  xmm4, xmm1, 2
        vpternlogd xmm3, xmm4, xmm1, $2A
        vptestmd k2, xmm3, [rip + COddBits]
        kandw   k1, k1, k2
        vpmovm2d xmm4, k1
        vpaddd  xmm0, xmm0, xmm4
        jmp     @@Add

@@No:
        vmovdqa32 xmm2, xmm16
        vzeroupper
        jmp     RegisterMaddExactCached

@@Add:
        vmovdqa xmm1, xmm0
        vmovdqa32 xmm0, xmm16
  // The product is canonical zero or normal, with exponent 64..253. Even
  // when ACC is tiny, a nonzero sum cannot underflow: either the product
  // bounds cancellation, or it is zero and the sum is ACC itself. Only an
  // ACC exponent above 253 needs the general adder.
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpud k1, xmm2, [rip + C253Field], 6
        kortestw k1, k1
        jnz     @@AddSlow
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm4, xmm2, xmm5
        vpternlogd xmm0, xmm4, [rip + CSignMask], $B0
  // Different exponents order the magnitudes. Equal ones do not shift
  // either operand, so their order does not affect the guard-bit sum.
        vpcmpud k1, xmm3, xmm2, 6
  // vblendmps xmm4{k1}, xmm0, xmm1 (L); xmm0{k1}, xmm1, xmm0 (S).
        db      $62, $F2, $7D, $09, $65, $E1
        db      $62, $F2, $75, $09, $65, $C0
        vpsubd  xmm2, xmm2, xmm3
        vpabsd  xmm2, xmm2
        vpsrld  xmm1, xmm2, 23
        vmovdqu xmm3, [rip + CGuardSeed]
        vpsllvd xmm3, xmm3, xmm1
        vpsrad  xmm3, xmm3, 8
        vpand   xmm0, xmm0, xmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        XOR     eax, eax
        vzeroupper
        ret

@@AddSlow:
        vzeroupper
        jmp     RegisterAddExact
end;

function MaddRegistersRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vmovdqu xmm2, [rcx]
        jmp     MaddRegistersCachedRN512
end;

function MaddRegistersRangeCachedRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // xmm2 holds ACC and is untouched until the addition.
  // All operands are canonical zero or have exponents 96..189. The product
  // has exponent 64..252 after the lost-bit correction, or is signed zero.
  // Start the separately rounded product while testing the multiplicand.
  // vmulps zmm5, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $E9
        vptestnmd k1, xmm0, [rip + CMantissa]
  // Check ACC while the product is in flight. Keep the raw ACC for
  // RegisterAddExact and use the corrected product for its exponent.
        vpand   xmm3, xmm2, [rip + CExpMask]
        vpcmpud k3, xmm3, [rip + C253Field], 6
        kortestw k1, k1
        jnz     @@CheckLost
@@Add:
        vmovdqa xmm1, xmm5
        vmovdqa xmm0, xmm2
  // The product is canonical zero or normal, with exponent 64..253. Even
  // when ACC is tiny, a nonzero sum cannot underflow: either the product
  // bounds cancellation, or it is zero and the sum is ACC itself. Only an
  // ACC exponent above 253 needs the general adder.
        vpand   xmm4, xmm1, [rip + CExpMask]
        kortestw k3, k3
        jnz     @@AddSlow
        vpsubd  xmm5, xmm3, xmm4
        vpabsd  xmm5, xmm5
        vpxor   xmm2, xmm2, xmm2
        vpcmpeqd xmm2, xmm3, xmm2
        vpternlogd xmm0, xmm2, [rip + CSignMask], $B0
        vpcmpud k1, xmm4, xmm3, 6
  // vblendmps xmm4{k1}, xmm0, xmm1 (L); xmm0{k1}, xmm1, xmm0 (S).
        db      $62, $F2, $7D, $09, $65, $E1
        db      $62, $F2, $75, $09, $65, $C0
        vpsrld  xmm1, xmm5, 23
        vmovdqu xmm3, [rip + CGuardSeed]
        vpsllvd xmm3, xmm3, xmm1
        vpsrad  xmm3, xmm3, 8
        vpand   xmm0, xmm0, xmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        XOR     eax, eax
        vzeroupper
        ret

@@CheckLost:
  // In the certified range a nonzero product is normal. Its exponent
  // excludes both zero inputs, including negative zero, in one test.
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Add
        vptestmd k2, xmm5, [rip + CExpMask]
        kandw   k1, k1, k2
  // Negative Booth digits: odd bits of B except where both preceding
  // bits are set. The two shifts are independent of each other.
        vpslld  xmm0, xmm1, 1
        vpslld  xmm4, xmm1, 2
        vpternlogd xmm0, xmm4, xmm1, $2A
        vptestmd k2, xmm0, [rip + COddBits]
        kandw   k1, k1, k2
        vpmovm2d xmm4, k1
        vpaddd  xmm5, xmm5, xmm4
        jmp     @@Add

@@AddSlow:
        vzeroupper
        jmp     RegisterAddExact
end;

function MaddRegistersRangeRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vmovdqu xmm2, [rcx]
        jmp     MaddRegistersRangeCachedRN512
end;
// All source vectors are immutable over the span and have the original
// bounded range proof. Operation 0/1/2: MULA/MADDA/MADD. Keep ACC and every
// VF output private until the entire span has followed the exact SAE path.
function MaddRegionRun(VF, ACC: PPS2Reg128; Plan: PPS2VUMaddRegion; Scratch: PPS2Reg128): NativeUInt;
asm
        .       PUSHNV RBX
        .       PUSHNV RSI
        .       PUSHNV RDI
        .       PUSHNV R12
        .       PUSHNV R13
        .       SAVENV XMM6
        mov     rbx, rcx
        mov     rsi, rdx
        mov     rdi, r8
        mov     r12, r9
        mov     r10d, [rdi]
        cmp     r10d, 8
        jb      @@No
        cmp     r10d, 48
        ja      @@No
        lea     r13, [rdi + 4]
        mov     r11, r12
        vmovdqu xmm6, [rsi]
        kxorw   k4, k4, k4
@@Next:
        mov     eax, [r13]
        vmovdqu xmm0, [rbx + rax]
        mov     eax, [r13 + 4]
        vpbroadcastd xmm1, [rbx + rax]
        vptestnmd k1, xmm0, [rip + CMantissa]
        vptestmd k2, xmm0, [rip + CExpMask]
        kandw   k1, k1, k2
        vptestmd k2, xmm1, [rip + CExpMask]
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@Lost

@@Plain:
  // vmulps zmm0, zmm0, zmm1, {rz-sae} (the assembler omits the rounding).
        db      $62, $F1, $7C, $78, $59, $C1
        jmp     @@Product

@@Lost:
  // (MulLostBitLanes with mask registers; the range is checked above.)
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  xmm3, xmm1, 1
        vpand   xmm3, xmm3, xmm1
        vpslld  xmm3, xmm3, 1                 // where bits 2I and 2I-1 are both set
        vpternlogd xmm3, xmm1, [rip + COddBits], $08  // B and not that, odd bits 1..15
        vptestmd k2, xmm3, xmm3              // a negative digit
        kandw   k1, k1, k2
        vpmovm2d xmm4, k1
        db      $62, $F1, $7C, $78, $59, $C1
        vpaddd  xmm0, xmm0, xmm4
        jmp     @@Product

@@Product:
        cmp     dword ptr[r13 + 12], 0
        je      @@SetACC
        vmovdqa xmm1, xmm0
        vmovdqa xmm0, xmm6
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpud k1, xmm2, [rip + C253Field], 6
        kortestw k1, k1
        jnz     @@No
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm4, xmm2, xmm5
        vpternlogd xmm0, xmm4, [rip + CSignMask], $B0
  // Different exponents order the magnitudes. Equal ones do not shift
  // either operand, so their order does not affect the guard-bit sum.
        vpcmpud k1, xmm3, xmm2, 6
  // vblendmps xmm4{k1}, xmm0, xmm1 (L); xmm0{k1}, xmm1, xmm0 (S).
        db      $62, $F2, $7D, $09, $65, $E1
        db      $62, $F2, $75, $09, $65, $C0
        vpsubd  xmm2, xmm2, xmm3
        vpabsd  xmm2, xmm2
        vpsrld  xmm1, xmm2, 23
        vmovdqu xmm3, [rip + CGuardSeed]
        vpsllvd xmm3, xmm3, xmm1
        vpsrad  xmm3, xmm3, 8
        vpand   xmm0, xmm0, xmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        cmp     dword ptr[r13 + 12], 1
        je      @@SetACC
        vmovdqu [r11], xmm0
        jmp     @@Flags
@@SetACC:
        vmovdqa xmm6, xmm0
@@Flags:
        vptestnmd k1, xmm0, [rip + CAbsMask]
        vpmovd2m k2, xmm0
        kshiftlw k2, k2, 4
        korw    k1, k1, k2
        korw    k4, k4, k1
        add     r13, 16
        add     r11, 16
        dec     r10d
        jnz     @@Next
  // No observation or use of a preceding VF output occurs inside the span.
  // Commit the original VF outputs in their order, including overwrites.
        mov     r10d, [rdi]
        lea     r13, [rdi + 4]
        mov     r11, r12
@@Commit:
        cmp     dword ptr[r13 + 12], 2
        jne     @@Skip
        mov     eax, [r13 + 8]
        test    eax, eax                     // VF0 does not take the result
        jz      @@Skip
        vmovdqu xmm0, [r11]
        vmovdqu [rbx + rax], xmm0
@@Skip:
        add     r13, 16
        add     r11, 16
        dec     r10d
        jnz     @@Commit
        vmovdqu [rsi], xmm6
        kmovw   eax, k4
        vzeroupper
        jmp     @@Done
@@No:
        mov     eax, $FFFFFFFF
        vzeroupper
@@Done:
end;

const
  CParallelWeightLanes: array[0..15] of Cardinal = (0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3);

// Independent full-field products. The caller has certified canonical
// input magnitudes, so the original SAE product and Booth correction are
// sufficient for every lane, with no host exception or range change.
function MulParallelRegionRun(VF: PPS2Reg128; I: Cardinal; Plan: PPS2VUParallelMulRegion): NativeUInt;
asm
        .       NOFRAME
        mov     r10d, [r8]
        cmp     r10d, 3
        jb      @@No
        cmp     r10d, 4
        ja      @@No
        mov     eax, [r8 + 12]
        vmovdqu xmm0, [rcx + rax]
        mov     eax, [r8 + 16]
        vinserti32x4 zmm0, zmm0, [rcx + rax], 1
        mov     eax, [r8 + 20]
        vinserti32x4 zmm0, zmm0, [rcx + rax], 2
        mov     eax, [r8 + 24]
        vinserti32x4 zmm0, zmm0, [rcx + rax], 3
        cmp     dword ptr [r8 + 4], 0
        jne     @@Scalar
        mov     eax, [r8 + 28]
        vmovdqu xmm1, [rcx + rax]
        mov     eax, [r8 + 32]
        vinserti32x4 zmm1, zmm1, [rcx + rax], 1
        mov     eax, [r8 + 36]
        vinserti32x4 zmm1, zmm1, [rcx + rax], 2
        mov     eax, [r8 + 40]
        vinserti32x4 zmm1, zmm1, [rcx + rax], 3
        jmp     @@Product
@@Scalar:
        cmp     dword ptr [r8 + 4], 2
        jne     @@Broadcast
        vpbroadcastd zmm1, edx
        jmp     @@Product
@@Broadcast:
        cmp     dword ptr [r8 + 4], 1
        jne     @@No
        mov     eax, [r8 + 28]
        vmovd   xmm1, [rcx + rax]
        mov     eax, [r8 + 32]
        vpinsrd xmm1, xmm1, [rcx + rax], 1
        mov     eax, [r8 + 36]
        vpinsrd xmm1, xmm1, [rcx + rax], 2
        mov     eax, [r8 + 40]
        vpinsrd xmm1, xmm1, [rcx + rax], 3
        vmovdqu32 zmm2, [rip + CParallelWeightLanes]
        vpermd  zmm1, zmm2, zmm1
@@Product:
        vpbroadcastd zmm16, [rip + CExpMask]
        vpbroadcastd zmm17, [rip + CMantissa]
        vpbroadcastd zmm18, [rip + COddBits]
        vptestnmd k1, zmm0, zmm17
        vptestmd k2, zmm0, zmm16
        kandw   k1, k1, k2
        vptestmd k2, zmm1, zmm16
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
  // vmulps zmm0, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $C1
        jmp     @@Commit
@@Lost:
        cmp     byte ptr [rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  zmm3, zmm1, 1
        vpandd  zmm3, zmm3, zmm1
        vpslld  zmm3, zmm3, 1
        vpternlogd zmm3, zmm1, zmm18, $08
        vptestmd k2, zmm3, zmm3
        kandw   k1, k1, k2
        vpmovm2d zmm4, k1
        db      $62, $F1, $7C, $78, $59, $C1
        vpaddd  zmm0, zmm0, zmm4
@@Commit:
        mov     eax, [r8 + 44]
        test    eax, eax
        jz      @@Second
        vmovdqu [rcx + rax], xmm0
@@Second:
        mov     eax, [r8 + 48]
        test    eax, eax
        jz      @@Third
        vextracti32x4 [rcx + rax], zmm0, 1
@@Third:
        mov     eax, [r8 + 52]
        test    eax, eax
        jz      @@Fourth
        vextracti32x4 [rcx + rax], zmm0, 2
@@Fourth:
        mov     eax, [r8 + 56]
        test    eax, eax
        jz      @@Flags
        vextracti32x4 [rcx + rax], zmm0, 3
@@Flags:
        vpbroadcastd zmm23, [rip + CAbsMask]
        vptestnmd k1, zmm0, zmm23
        vpmovd2m k2, zmm0
        kmovw   eax, k1
        mov     ecx, eax
        shr     ecx, 8
        or      eax, ecx
        mov     ecx, eax
        shr     ecx, 4
        or      eax, ecx
        and     eax, 15
        kmovw   edx, k2
        mov     ecx, edx
        shr     ecx, 8
        or      edx, ecx
        mov     ecx, edx
        shr     ecx, 4
        or      edx, ecx
        and     edx, 15
        shl     edx, 4
        or      eax, edx
        vzeroupper
        ret
@@No:
        vzeroupper
        mov     eax, -1
end;

// Independent ACC chains share each vector; their broadcast weights may
// come from the same register or from different registers.
// Transpose only the broadcast lanes. The two rounded operations and the
// PS2 multiplier correction are identical in each four-field group.
const
  MaddRangeMin: array[0..3] of Cardinal = ($30000000, $30000000, $30000000, $30000000);
  MaddRangeWidth: array[0..3] of Cardinal = ($2EFFFFFF, $2EFFFFFF, $2EFFFFFF, $2EFFFFFF);

// A four-term matrix starts with VF0.w = 1 and three weighted columns.
// A two-term vector pair starts with a full product and one weighted
// column. Both keep the penultimate ACC and the per-group sticky masks.
function MaddStageDirectRun(VF, Stage: PPS2Reg128; Plan: PPS2VUParallelMaddRegion; CheckRange: Boolean): NativeUInt;
asm
        .       NOFRAME
        vpbroadcastd zmm16, [rip + CExpMask]
        vpbroadcastd zmm17, [rip + CMantissa]
        vpbroadcastd zmm18, [rip + COddBits]
        vpbroadcastd zmm19, [rip + C253Field]
        vpbroadcastd zmm20, [rip + CSignMask]
        vpbroadcastd zmm21, [rip + CGuardSeed]
        vpbroadcastd zmm23, [rip + CAbsMask]
        vpxord  zmm24, zmm24, zmm24

        cmp     dword ptr [r8], 2
        je      @@PairInputs
        cmp     dword ptr [rcx + 12], $3F800000
        jne     @@No
        // Four complete shared columns and their four weight registers.
        // Keep the actual raw source bytes through validation and use.
        mov     eax, [r8 + 24]
        vmovdqu32 xmm26, [rcx + rax]
        mov     eax, [r8 + 96]
        vinserti32x4 zmm26, zmm26, [rcx + rax], 1
        mov     eax, [r8 + 168]
        vinserti32x4 zmm26, zmm26, [rcx + rax], 2
        mov     eax, [r8 + 240]
        vinserti32x4 zmm26, zmm26, [rcx + rax], 3
        mov     eax, [r8 + 28]
        vmovdqu32 xmm27, [rcx + rax]
        mov     eax, [r8 + 100]
        vinserti32x4 zmm27, zmm27, [rcx + rax], 1
        mov     eax, [r8 + 172]
        vinserti32x4 zmm27, zmm27, [rcx + rax], 2
        mov     eax, [r8 + 244]
        vinserti32x4 zmm27, zmm27, [rcx + rax], 3
        vshufi32x4 zmm25, zmm26, zmm26, $00
        test    r9b, r9b
        jz      @@SeedGuard
        jmp     @@CheckInputs

@@PairInputs:
        // Two shared columns, zero in the unused halves, four complete
        // weights. Only the second product uses a broadcast field.
        mov     eax, [r8 + 24]
        vmovdqu32 xmm26, [rcx + rax]
        mov     eax, [r8 + 96]
        vinserti32x4 zmm26, zmm26, [rcx + rax], 1
        mov     eax, [r8 + 32]
        vmovdqu32 xmm27, [rcx + rax]
        mov     eax, [r8 + 36]
        vinserti32x4 zmm27, zmm27, [rcx + rax], 1
        mov     eax, [r8 + 40]
        vinserti32x4 zmm27, zmm27, [rcx + rax], 2
        mov     eax, [r8 + 44]
        vinserti32x4 zmm27, zmm27, [rcx + rax], 3
@@CheckInputs:
        // The same complete-register predicate as MaddRangeInputs, not
        // only the broadcast lanes that the numerical terms consume.
        vpbroadcastd zmm28, [rip + MaddRangeMin]
        vpbroadcastd zmm29, [rip + MaddRangeWidth]
        vpandd  zmm0, zmm26, zmm23
        vpandd  zmm1, zmm27, zmm23
        vptestmd k1, zmm0, zmm0
        vptestmd k2, zmm1, zmm1
        vpsubd  zmm0, zmm0, zmm28
        vpsubd  zmm1, zmm1, zmm28
        vpcmpud k3, zmm0, zmm29, 6
        vpcmpud k4, zmm1, zmm29, 6
        kandw   k1, k1, k3
        kandw   k2, k2, k4
        korw    k1, k1, k2
        kortestw k1, k1
        jnz     @@No
        cmp     dword ptr [r8], 2
        jne     @@Seed

        vshufi32x4 zmm0, zmm26, zmm26, $00
        vmovdqa32 zmm1, zmm27
  // vmulps zmm5, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $E9
        vptestnmd k1, zmm26, zmm17
        vptestmd k2, zmm26, zmm16
        kandw   k1, k1, k2
        kmovw   r9d, k1
        test    r9d, $0F
        jz      @@PairSeed
        call    @@Correct
@@PairSeed:
        vmovdqa32 zmm25, zmm5
        vshufi32x4 zmm0, zmm26, zmm26, $55
        vmovdqu32 zmm2, [r8 + 104]
        vpermd  zmm1, zmm2, zmm27
  // vmulps zmm5, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $E9
        vptestnmd k4, zmm25, zmm23
        vpmovd2m k5, zmm25
        test    r9d, $F0
        jz      @@PairAdd
        call    @@Correct
@@PairAdd:
        vmovdqa32 zmm1, zmm5
        jmp     @@LastAdd

@@SeedGuard:
        // Existing direct stage API for already certified callers.
        vpandd  zmm2, zmm25, zmm16
        vpcmpud k1, zmm2, zmm19, 6
        vptestmd k2, zmm2, zmm2
        vptestmd k3, zmm25, zmm23
        kxorw   k2, k2, k3
        korw    k1, k1, k2
        kortestw k1, k1
        jnz     @@No
@@Seed:
        vptestnmd k4, zmm25, zmm23
        vpmovd2m k5, zmm25

        // The three weighted columns are independent of ACC. Start all
        // products before serializing on the separately rounded sums.
        // Only a nonzero power of two can need the Booth correction.
        vptestnmd k1, zmm26, zmm17
        vptestmd k2, zmm26, zmm16
        kandw   k1, k1, k2
        kmovw   r9d, k1

        vshufi32x4 zmm0, zmm26, zmm26, $55
        vextracti32x4 xmm1, zmm27, 1
        vmovdqu32 zmm2, [r8 + 104]
        vpermd  zmm1, zmm2, zmm1
  // vmulps zmm5, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $E9
        test    r9d, $F0
        jz      @@Column1
        call    @@Correct
@@Column1:
        vmovdqa32 zmm28, zmm5

        vshufi32x4 zmm0, zmm26, zmm26, $AA
        vextracti32x4 xmm1, zmm27, 2
        vmovdqu32 zmm2, [r8 + 176]
        vpermd  zmm1, zmm2, zmm1
  // vmulps zmm5, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $E9
        test    r9d, $F00
        jz      @@Column2
        call    @@Correct
@@Column2:
        vmovdqa32 zmm29, zmm5

        vshufi32x4 zmm0, zmm26, zmm26, $FF
        vextracti32x4 xmm1, zmm27, 3
        vmovdqu32 zmm2, [r8 + 248]
        vpermd  zmm1, zmm2, zmm1
  // vmulps zmm5, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $E9
        test    r9d, $F000
        jz      @@Column3
        call    @@Correct
@@Column3:
        vmovdqa32 zmm30, zmm5

        vmovdqa32 zmm1, zmm28
        call    @@Add
        test    eax, eax
        jz      @@No
        vmovdqa32 zmm25, zmm0

        vmovdqa32 zmm1, zmm29
        call    @@Add
        test    eax, eax
        jz      @@No
        vmovdqa32 zmm25, zmm0

        vmovdqa32 zmm1, zmm30
@@LastAdd:
        call    @@Add
        test    eax, eax
        jz      @@No
@@Stage:
        vmovdqu32 [rdx], zmm0
        vmovdqu32 [rdx + 64], zmm25
        kmovw   eax, k4
        mov     [rdx + 128], eax
        kmovw   eax, k5
        mov     [rdx + 132], eax
        xor     eax, eax
        jmp     @@Done
@@Correct:
        cmp     byte ptr [rip + PS2MulLostBit], 0
        je      @@Plain
        vptestnmd k1, zmm0, zmm17
        vptestmd k2, zmm0, zmm16
        kandw   k1, k1, k2
        vptestmd k2, zmm1, zmm16
        kandw   k1, k1, k2
        vpslld  zmm3, zmm1, 1
        vpslld  zmm4, zmm1, 2
        vpternlogd zmm3, zmm4, zmm1, $2A
        vptestmd k2, zmm3, zmm18
        kandw   k1, k1, k2
        vpmovm2d zmm4, k1
        vpaddd  zmm5, zmm5, zmm4
@@Plain:
        ret

@@Add:
        vmovdqa32 zmm0, zmm25
        vpandd  zmm2, zmm0, zmm16
        vpandd  zmm3, zmm1, zmm16
        vpcmpud k1, zmm2, zmm19, 6
        kortestw k1, k1
        jnz     @@MathNo
        vpcmpd  k1, zmm2, zmm24, 0
        vpmovm2d zmm4, k1
        vpternlogd zmm0, zmm4, zmm20, $B0
        vpcmpud k1, zmm3, zmm2, 6
  // vblendmps zmm4{k1}, zmm0, zmm1; zmm0{k1}, zmm1, zmm0.
        db      $62, $F2, $7D, $49, $65, $E1
        db      $62, $F2, $75, $49, $65, $C0
        vpsubd  zmm2, zmm2, zmm3
        vpabsd  zmm2, zmm2
        vpsrld  zmm1, zmm2, 23
        vpsllvd zmm3, zmm21, zmm1
        vpsrad  zmm3, zmm3, 8
        vpandd  zmm0, zmm0, zmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}.
        db      $62, $F1, $5C, $78, $58, $C0
        vptestnmd k1, zmm0, zmm23
        vpmovd2m k2, zmm0
        korw    k4, k4, k1
        korw    k5, k5, k2
        mov     eax, 1
        ret
@@MathNo:
        xor     eax, eax
        ret
@@No:
        mov     eax, $FFFFFFFF
@@Done:
        vzeroupper
end;


function MaddParallelRegionRun(VF, ACC: PPS2Reg128; Plan: PPS2VUParallelMaddRegion; StageMode: Cardinal): NativeUInt;
asm
        .       PUSHNV RBX
        .       PUSHNV RSI
        .       PUSHNV RDI
        .       SAVENV XMM6
        mov     rbx, rcx
        mov     rsi, rdx
        mov     rdi, r8
        mov     r8d, r9d
        mov     r10d, [rdi]
        mov     r11d, [rdi + 4]
        cmp     r10d, 1
        jb      @@No
        cmp     r10d, 24
        ja      @@No
        mov     eax, [rdi + 1760]            // FirstRemaining
        test    eax, eax
        jnz     @@Independent
        cmp     r10d, 1
        jne     @@No
        vbroadcasti32x4 zmm6, [rsi]         // common live ACC, no MULA
        jmp     @@GroupGuard
@@Independent:
        cmp     r10d, 2
        jb      @@No
        cmp     r10d, eax
        jne     @@No
@@GroupGuard:
        cmp     r11d, 2
        jb      @@No
        cmp     r11d, 4
        ja      @@No
        mov     eax, [rdi + 1752]            // PartialCount
        test    eax, eax
        jnz     @@PartialGuard
        cmp     dword ptr [rdi + 1756], 0
        jne     @@No
        jmp     @@FullGroups
@@PartialGuard:
        cmp     eax, 2
        jb      @@No
        cmp     eax, r10d
        jae     @@No
        cmp     r11d, 3
        jb      @@No
        mov     ecx, r10d
        sub     ecx, eax
        inc     ecx
        cmp     ecx, [rdi + 1756]            // CaptureAt
        jne     @@No
@@FullGroups:
        lea     r9, [rdi + 24]
        vpbroadcastd zmm16, [rip + CExpMask]
        vpbroadcastd zmm17, [rip + CMantissa]
        vpbroadcastd zmm18, [rip + COddBits]
        vpbroadcastd zmm19, [rip + C253Field]
        vpbroadcastd zmm20, [rip + CSignMask]
        vpbroadcastd zmm21, [rip + CGuardSeed]
        vpbroadcastd zmm23, [rip + CAbsMask]
        vpxord  zmm24, zmm24, zmm24
        kxorw   k4, k4, k4
        kxorw   k5, k5, k5
@@Next:
        mov     eax, [r9]
        vbroadcasti32x4 zmm0, [rbx + rax]
        mov     eax, [r9 + 4]
        cmp     eax, -1
        je      @@SeparateWeights
        vmovdqu xmm1, [rbx + rax]
        vmovdqu32 zmm2, [r9 + 8]
        jmp     @@PermuteWeights
@@SeparateWeights:
        mov     eax, [r9 + 8]
        vmovd   xmm1, [rbx + rax]
        mov     eax, [r9 + 12]
        vpinsrd xmm1, xmm1, [rbx + rax], 1
        mov     eax, [r9 + 16]
        vpinsrd xmm1, xmm1, [rbx + rax], 2
        mov     eax, [r9 + 20]
        vpinsrd xmm1, xmm1, [rbx + rax], 3
        vmovdqu32 zmm2, [rip + CParallelWeightLanes]
@@PermuteWeights:
        vpermd  zmm1, zmm2, zmm1
        vptestnmd k1, zmm0, zmm17
        vptestmd k2, zmm0, zmm16
        kandw   k1, k1, k2
        vptestmd k2, zmm1, zmm16
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
  // vmulps zmm0, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $C1
        jmp     @@Product
@@Lost:
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  zmm3, zmm1, 1
        vpandd  zmm3, zmm3, zmm1
        vpslld  zmm3, zmm3, 1
        vpternlogd zmm3, zmm1, zmm18, $08
        vptestmd k2, zmm3, zmm3
        kandw   k1, k1, k2
        vpmovm2d zmm4, k1
        db      $62, $F1, $7C, $78, $59, $C1
        vpaddd  zmm0, zmm0, zmm4
@@Product:
        cmp     r10d, [rdi + 1760]
        je      @@SetACC
        vmovdqa32 zmm1, zmm0
        vmovdqa32 zmm0, zmm6
        vpandd  zmm2, zmm0, zmm16
        vpandd  zmm3, zmm1, zmm16
        vpcmpud k1, zmm2, zmm19, 6
        kortestw k1, k1
        jnz     @@No
        vpcmpd  k1, zmm2, zmm24, 0
        vpmovm2d zmm4, k1
        vpternlogd zmm0, zmm4, zmm20, $B0
        vpcmpud k1, zmm3, zmm2, 6
  // vblendmps zmm4{k1}, zmm0, zmm1; zmm0{k1}, zmm1, zmm0
        db      $62, $F2, $7D, $49, $65, $E1
        db      $62, $F2, $75, $49, $65, $C0
        vpsubd  zmm2, zmm2, zmm3
        vpabsd  zmm2, zmm2
        vpsrld  zmm1, zmm2, 23
        vpsllvd zmm3, zmm21, zmm1
        vpsrad  zmm3, zmm3, 8
        vpandd  zmm0, zmm0, zmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        cmp     r10d, 1
        je      @@Flags
@@SetACC:
        vmovdqa32 zmm6, zmm0
@@Flags:
        vptestnmd k1, zmm0, zmm23
        vpmovd2m k2, zmm0
        korw    k4, k4, k1
        korw    k5, k5, k2
        cmp     r10d, [rdi + 1756]            // capture the incomplete chain
        jne     @@Advance
        cmp     r11d, 3
        jne     @@SaveFourth
        vextracti32x4 xmm25, zmm6, 2
        vinserti32x4 zmm6, zmm6, xmm6, 2
        jmp     @@Advance
@@SaveFourth:
        vextracti32x4 xmm25, zmm6, 3
        vinserti32x4 zmm6, zmm6, xmm6, 3
@@Advance:
        add     r9, 72
        dec     r10d
        jnz     @@Next
  // No output is visible before all chains succeed. A staged caller
  // retires each chain at its original pair instead of writing VFs here.
        test    r8d, r8d
        jnz     @@Stage
  // Commit the destination VFs in guest order and the last chain's ACC.
        mov     eax, [rdi + 8]
        test    eax, eax
        jz      @@Second
        vmovdqu [rbx + rax], xmm0
@@Second:
        mov     eax, [rdi + 12]
        test    eax, eax
        jz      @@SecondACC
        vextracti32x4 [rbx + rax], zmm0, 1
@@SecondACC:
        cmp     r11d, 2
        jne     @@Third
        vextracti32x4 [rsi], zmm6, 1
        jmp     @@Fold
@@Third:
        mov     eax, [rdi + 16]
        test    eax, eax
        jz      @@ThirdACC
        vextracti32x4 [rbx + rax], zmm0, 2
@@ThirdACC:
        cmp     r11d, 3
        jne     @@Fourth
        cmp     dword ptr [rdi + 1752], 0
        jne     @@PartialACC
        vextracti32x4 [rsi], zmm6, 2
        jmp     @@Fold
@@Fourth:
        mov     eax, [rdi + 20]
        test    eax, eax
        jz      @@FourthACC
        vextracti32x4 [rbx + rax], zmm0, 3
@@FourthACC:
        cmp     dword ptr [rdi + 1752], 0
        jne     @@PartialACC
        vextracti32x4 [rsi], zmm6, 3
        jmp     @@Fold
@@PartialACC:
        vmovdqu32 [rsi], xmm25
@@Fold:
        kmovw   eax, k4
        mov     ecx, eax
        shr     ecx, 8
        or      eax, ecx
        mov     ecx, eax
        shr     ecx, 4
        or      eax, ecx
        and     eax, 15
        kmovw   edx, k5
        mov     ecx, edx
        shr     ecx, 8
        or      edx, ecx
        mov     ecx, edx
        shr     ecx, 4
        or      edx, ecx
        and     edx, 15
        shl     edx, 4
        or      eax, edx
        vzeroupper
        jmp     @@Done
@@Stage:
  // RSI is the caller's private stage, not the architectural ACC.
        vmovdqu32 [rsi], zmm0
        vmovdqu32 [rsi + 64], zmm6
        kmovw   eax, k4
        mov     [rsi + 128], eax
        kmovw   eax, k5
        mov     [rsi + 132], eax
        xor     eax, eax
        vzeroupper
        jmp     @@Done
@@No:
        mov     eax, $FFFFFFFF
        vzeroupper
@@Done:
end;

const
  // Loop operands with exponents 77..189 give a nonzero product in
  // 27..252 before Booth correction, at least 26 afterwards. Even a
  // cancellation down to half an ulp (24 bits) stays normal.
  CLoopMulMin: Cardinal = 77 shl 23;
  CLoopMulSpan: Cardinal = (189 - 77) shl 23;
  CWideMulMin: Cardinal = 96 shl 23;
  CWideMulSpan: Cardinal = (189 - 96) shl 23;
  CWideAddMax: Cardinal = $7E800000;
  CWideAddMin: Cardinal = 32 shl 23;
  CWideAddSpan: Cardinal = (253 - 32) shl 23;
  CWideFixedLast: Cardinal = $4E800000;
  CWideOneFloat: Cardinal = $3F800000;
  CVertexQuotientShuffle: array[0..15] of Cardinal = (0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3);
  CVertexFlagShift: array[0..3] of Cardinal = (0, 4, 8, 12);
  CVertexFlagNibble: array[0..3] of Cardinal = (15, 15, 15, 15);
  CVertexFlagReverse: array[0..15] of Byte = (0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15);

// Broadcast a live register into all independent turns, or initialize a
// read-before-write private slot. No host floating-point flags are used.
procedure PS2WideLoopInit(VF: PPS2VUWideVF; Registers: PPS2Reg128; Slots: PByte; Count: Integer);
asm
        .       NOFRAME
        test    r9d, r9d
        jle     @@Done
        vpxord  zmm1, zmm1, zmm1
@@Next:
        movzx   eax, byte ptr [r8]
        test    al, $80
        jnz     @@Zero
        shl     eax, 4
        vbroadcasti32x4 zmm0, [rdx + rax]
        shl     eax, 2
        vmovdqu32 [rcx + rax], zmm0
        jmp     @@Advance
@@Zero:
        and     eax, $7F
        shl     eax, 6
        vmovdqu32 [rcx + rax], zmm1
@@Advance:
        inc     r8
        dec     r9d
        jnz     @@Next
        vzeroupper
@@Done:
end;

// Inputs are already proved to be within the affine read spans. Pack all
// four turn lanes at once, duplicating only the last real lane. A carried
// register's initial lane comes from the original live scratch register.
procedure PS2WideLoopGather(VF: PPS2VUWideVF; Inputs: PPS2VUWideGatherInput; Count: Integer;
  Context: PPS2VUWideGatherContext);
asm
        .       PUSHNV RBX
        .       PUSHNV RDI
        mov     rbx, rcx
        mov     rdi, rdx
        test    r8d, r8d
        jle     @@Done
@@Next:
        mov     eax, [r9 + 24]
        sub     eax, [rdi + 12] // previous turn for a carried input
        mov     ecx, [r9 + 28]
        test    eax, eax
        jns     @@Address
        cmp     ecx, 1
        je      @@Advance      // original live value, already replicated
@@Address:
        add     eax, ecx
        dec     eax
        mov     r10d, [rdi + 8]
        imul    eax, r10d
        add     eax, [rdi + 4]
        mov     r11d, [rdi + 16]
        mov     r11, [r9 + r11 * 8]
        add     r11, rax
        vbroadcasti32x4 zmm0, [r11]
        cmp     ecx, 4
        jne     @@LaneOne
        sub     r11, r10
        vinserti32x4 zmm0, zmm0, [r11], 2
@@LaneOne:
        cmp     ecx, 3
        jb      @@LaneZero
        sub     r11, r10
        vinserti32x4 zmm0, zmm0, [r11], 1
@@LaneZero:
        mov     eax, [rdi]
        cmp     ecx, 2
        jb      @@Store
        cmp     dword ptr [r9 + 24], 0
        jne     @@MemoryZero
        cmp     dword ptr [rdi + 12], 0
        je      @@MemoryZero
        vinserti32x4 zmm0, zmm0, [rbx + rax], 0
        jmp     @@Store
@@MemoryZero:
        sub     r11, r10
        vinserti32x4 zmm0, zmm0, [r11], 0
@@Store:
        vmovdqu32 [rbx + rax], zmm0
@@Advance:
        add     rdi, 20
        dec     r8d
        jnz     @@Next
@@Done:
        vzeroupper
end;

// Term offsets are byte offsets into the private transposed register file.
// Operations: MUL, MADD, MIN, MAX, FTOI0, copy, ITOF0, ADD.
// ACC stays in a private volatile ZMM; copy terms preserve original memory order.
// A failed range check never exposes scratch values or output flags.
function WideLoopRun(VF: PPS2VUWideVF; Terms: PPS2VUWideLoopTerm; Count: Integer; Context: PPS2VUWideCompactContext): Boolean;
asm
        .       PUSHNV RBX
        .       PUSHNV RDI
        mov     rbx, rcx
        mov     rdi, rdx
        mov     r10d, r8d
        mov     r11, [r9 + 8]
        test    r10d, r10d
        jle     @@No
        vpbroadcastd zmm16, [rip + CExpMask]
        vpbroadcastd zmm17, [rip + CLoopMulMin]
        vpbroadcastd zmm18, [rip + CLoopMulSpan]
        vpbroadcastd zmm19, [rip + CWideAddMax]
        vpbroadcastd zmm21, [rip + CGuardSeed]
        vpbroadcastd zmm23, [rip + CAbsMask]
        vpxord  zmm24, zmm24, zmm24
        vpxord  zmm25, zmm25, zmm25 // private ACC
        vpbroadcastd zmm26, [rip + CMantissa]
        vpbroadcastd zmm27, [rip + COddBits]
        vpbroadcastd zmm28, [rip + CWideFixedLast]
        vpbroadcastd zmm20, [rip + CSignMask]
        vpbroadcastd zmm29, [rip + CWideOneFloat]
        vpbroadcastd zmm30, [rip + CWideAddSpan]
        vpbroadcastd zmm31, [rip + CWideAddMin]
        kxorw   k4, k4, k4
        kxorw   k5, k5, k5
        kxorw   k6, k6, k6
        kxorw   k7, k7, k7
@@Next:
        mov     eax, [rdi]
        vmovdqu32 zmm0, [rbx + rax]
        mov     r8d, [rdi + 12]
        and     r8d, 7
        cmp     r8d, 4
        je      @@Fixed
        cmp     r8d, 5
        je      @@PlainStore
        cmp     r8d, 6
        je      @@Itof
        mov     eax, [rdi + 4]
        vmovdqu32 zmm1, [rbx + rax]
        cmp     r8d, 2
        jae     @@Broadcast
  // Validate only the source fields used before their next original write.
        mov     eax, [rdi + 24]
        test    eax, eax
        jz      @@CheckB
        kmovw   k3, eax
        vpandd  zmm2, zmm0, zmm16
        vpsubd  zmm3, zmm2, zmm17
        vpcmpud k1, zmm3, zmm18, 6
        vptestmd k2, zmm2, zmm2
        kandw   k1, k1, k2
        vptestmd k6, zmm0, zmm23
        kxorw   k6, k6, k2
        korw    k1, k1, k6
        kandw   k1, k1, k3
        kortestw k1, k1
        jnz     @@No
@@CheckB:
        mov     eax, [rdi + 28]
        test    eax, eax
        jz      @@Broadcast
        kmovw   k3, eax
        vpandd  zmm2, zmm1, zmm16
        vpsubd  zmm3, zmm2, zmm17
        vpcmpud k1, zmm3, zmm18, 6
        vptestmd k2, zmm2, zmm2
        kandw   k1, k1, k2
        vptestmd k6, zmm1, zmm23
        kxorw   k6, k6, k2
        korw    k1, k1, k6
        kandw   k1, k1, k3
        kortestw k1, k1
        jnz     @@No
@@Broadcast:
        mov     eax, [rdi + 16]
        cmp     eax, 4
        jae     @@Operands
        test    eax, eax
        jz      @@BroadcastX
        cmp     eax, 1
        je      @@BroadcastY
        cmp     eax, 2
        je      @@BroadcastZ
        vpshufd zmm1, zmm1, $FF
        jmp     @@Operands
@@BroadcastX:
        vpshufd zmm1, zmm1, $00
        jmp     @@Operands
@@BroadcastY:
        vpshufd zmm1, zmm1, $55
        jmp     @@Operands
@@BroadcastZ:
        vpshufd zmm1, zmm1, $AA
@@Operands:
        cmp     r8d, 7
        je      @@DirectAdd
        cmp     r8d, 2
        jae     @@Select
        mov     eax, [rdi + 20]
        cmp     eax, $FFFF
        je      @@MulActive
        kmovw   k3, eax
  // vmovdqa32 zmm0{k3}{z}, zmm0; vmovdqa32 zmm1{k3}{z}, zmm1.
        db      $62, $F1, $7D, $CB, $6F, $C0
        db      $62, $F1, $7D, $CB, $6F, $C9
@@MulActive:
        vptestnmd k1, zmm0, zmm26
        vptestmd k2, zmm0, zmm16
        kandw   k1, k1, k2
        vptestmd k2, zmm1, zmm16
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
  // vmulps zmm0, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $C1
        jmp     @@Product
@@Lost:
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  zmm3, zmm1, 1
        vpandd  zmm3, zmm3, zmm1
        vpslld  zmm3, zmm3, 1
        vpternlogd zmm3, zmm1, zmm27, $08
        vptestmd k2, zmm3, zmm3
        kandw   k1, k1, k2
        vpmovm2d zmm4, k1
        db      $62, $F1, $7C, $78, $59, $C1
        vpaddd  zmm0, zmm0, zmm4
@@Product:
        test    r8d, r8d
        jz      @@MathFlags
        test    byte ptr [rdi + 12], 8
        jz      @@SignedProduct
        vpxord  zmm0, zmm0, zmm20
@@SignedProduct:
        vmovdqa32 zmm1, zmm0
        vmovdqa32 zmm0, zmm25
        mov     eax, [rdi + 20]
        cmp     eax, $FFFF
        je      @@AccActive
        kmovw   k3, eax
        db      $62, $F1, $7D, $CB, $6F, $C0
@@AccActive:
        vpandd  zmm2, zmm0, zmm16
        vpandd  zmm3, zmm1, zmm16
        vpcmpud k1, zmm2, zmm19, 6
        kortestw k1, k1
        jnz     @@No
@@ClipAdd:
        vpcmpud k1, zmm3, zmm2, 6
  // vblendmps zmm4{k1}, zmm0, zmm1; zmm0{k1}, zmm1, zmm0
        db      $62, $F2, $7D, $49, $65, $E1
        db      $62, $F2, $75, $49, $65, $C0
        vpsubd  zmm2, zmm2, zmm3
        vpabsd  zmm2, zmm2
        vpsrld  zmm1, zmm2, 23
        vpsllvd zmm3, zmm21, zmm1
        vpsrad  zmm3, zmm3, 8
        vpandd  zmm0, zmm0, zmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
@@MathFlags:
        mov     eax, [rdi + 20]
        kmovw   k3, eax
        vptestnmd k1, zmm0, zmm23
        vpmovd2m k2, zmm0
        kandw   k6, k1, k3
        kandw   k7, k2, k3
        korw    k4, k4, k6
        korw    k5, k5, k7
        test    r11, r11
        jz      @@Store
        kmovw   eax, k6
        mov     [r11], ax
        kmovw   eax, k7
        mov     [r11 + 2], ax
        add     r11, 4
        jmp     @@Store
@@DirectAdd:
        test    byte ptr [rdi + 12], 8
        jz      @@SignedAdd
        vpxord  zmm1, zmm1, zmm20
@@SignedAdd:
        mov     eax, [rdi + 20]
        cmp     eax, $FFFF
        je      @@AddActive
        kmovw   k3, eax
        db      $62, $F1, $7D, $CB, $6F, $C0
        db      $62, $F1, $7D, $CB, $6F, $C9
@@AddActive:
        vpandd  zmm2, zmm0, zmm16
        vpandd  zmm3, zmm1, zmm16
        vpsubd  zmm4, zmm2, zmm31
        vpcmpud k1, zmm4, zmm30, 6
        vptestmd k2, zmm2, zmm2
        kandw   k1, k1, k2
        vpsubd  zmm4, zmm3, zmm31
        vpcmpud k3, zmm4, zmm30, 6
        vptestmd k2, zmm3, zmm3
        kandw   k3, k3, k2
        korw    k1, k1, k3
        kortestw k1, k1
        jnz     @@No
        vpcmpd  k1, zmm2, zmm24, 0
        vpmovm2d zmm4, k1
        vpternlogd zmm0, zmm4, zmm20, $B0
        vpcmpd  k1, zmm3, zmm24, 0
        vpmovm2d zmm4, k1
        vpternlogd zmm1, zmm4, zmm20, $B0
        jmp     @@ClipAdd
@@Select:
        vpsrad  zmm2, zmm0, 31
        vpsrld  zmm2, zmm2, 1
        vpxord  zmm0, zmm0, zmm2
        vpsrad  zmm2, zmm1, 31
        vpsrld  zmm2, zmm2, 1
        vpxord  zmm1, zmm1, zmm2
        cmp     r8d, 2
        je      @@Min
        vpmaxsd zmm0, zmm0, zmm1
        jmp     @@Restore
@@Min:
        vpminsd zmm0, zmm0, zmm1
@@Restore:
        vpsrad  zmm2, zmm0, 31
        vpsrld  zmm2, zmm2, 1
        vpxord  zmm0, zmm0, zmm2
        jmp     @@PlainStore
@@Itof:
        vcvtdq2ps zmm0, zmm0
        vmulps  zmm0, zmm0, zmm29
        jmp     @@PlainStore
@@Fixed:
        vpandd  zmm1, zmm0, zmm16
        vpcmpd  k1, zmm1, zmm24, 0
        vpcmpd  k2, zmm1, zmm28, 6
        vpmovm2d zmm2, k1
        vpmovm2d zmm1, k2
        vpsrad  zmm3, zmm0, 31
        vpxord  zmm3, zmm3, zmm23
        vpandd  zmm3, zmm3, zmm1
        vpord   zmm2, zmm2, zmm1
        vpandnd zmm2, zmm2, zmm0
        vcvttps2dq zmm0, zmm2
        vpord   zmm0, zmm0, zmm3
@@PlainStore:
        test    r11, r11
        jz      @@PlainMask
        mov     dword ptr [r11], 0
        add     r11, 4
@@PlainMask:
        mov     eax, [rdi + 20]
        kmovw   k3, eax
@@Store:
        mov     eax, [rdi + 8]
        cmp     eax, -1
        je      @@Advance
        cmp     eax, 2048
        jne     @@StoreVF
  // vmovdqa32 zmm25{k3}, zmm0 (private ACC remains in a volatile ZMM).
        db      $62, $61, $7D, $4B, $6F, $C8
        jmp     @@Advance
@@StoreVF:
  // vmovdqu32 [rbx + rax]{k3}, zmm0 (private masked VF write).
        db      $62, $F1, $7E, $4B, $7F, $04, $03
@@Advance:
        add     rdi, 32
        dec     r10d
        jnz     @@Next
        kmovw   eax, k4
        mov     [r9], ax
        kmovw   eax, k5
        mov     [r9 + 2], ax
        kmovw   eax, k6
        mov     [r9 + 4], ax
        kmovw   eax, k7
        mov     [r9 + 6], ax
        test    r11, r11
        jz      @@Success
        vmovdqu32 [r9 + 16], zmm25
@@Success:
        mov     eax, 1
        vzeroupper
        jmp     @@Done
@@No:
        xor     eax, eax
        vzeroupper
@@Done:
end;

// The same exact numerical datapath for one four-field register file.
// Operations: MUL, MADD, MIN, MAX and FTOI0. ACC is private register 32.
// The caller commits the private VF/ACC values only after full success.
function RegionNumericalRun(VF: PPS2Reg128; Terms: PPS2VUWideLoopTerm; Count: Integer; Flags: PPS2VUWideLoopFlags): Boolean;
asm
        .       PUSHNV RBX
        .       PUSHNV RDI
        mov     rbx, rcx
        mov     rdi, rdx
        mov     r10d, r8d
        test    r10d, r10d
        jle     @@No
        vpbroadcastd xmm16, [rip + CExpMask]
        vpbroadcastd xmm17, [rip + CWideMulMin]
        vpbroadcastd xmm18, [rip + CWideMulSpan]
        vpbroadcastd xmm19, [rip + CWideAddMax]
        vpbroadcastd xmm21, [rip + CGuardSeed]
        vpbroadcastd xmm23, [rip + CAbsMask]
        vpxord  xmm24, xmm24, xmm24
        vpxord  xmm25, xmm25, xmm25 // private ACC
        vpbroadcastd xmm26, [rip + CMantissa]
        vpbroadcastd xmm27, [rip + COddBits]
        vpbroadcastd xmm28, [rip + CWideFixedLast]
        vpbroadcastd xmm20, [rip + CSignMask]
        vpbroadcastd xmm29, [rip + CWideOneFloat]
        vpbroadcastd xmm30, [rip + CWideAddSpan]
        vpbroadcastd xmm31, [rip + CWideAddMin]
        kxorw   k4, k4, k4
        kxorw   k5, k5, k5
        kxorw   k6, k6, k6
        kxorw   k7, k7, k7
@@Next:
        mov     eax, [rdi]
        vmovdqu32 xmm0, [rbx + rax]
        mov     r8d, [rdi + 12]
        cmp     r8d, 4
        je      @@Fixed
        cmp     r8d, 5
        je      @@PlainStore
        cmp     r8d, 6
        je      @@Itof
        mov     eax, [rdi + 4]
        vmovdqu32 xmm1, [rbx + rax]
        cmp     r8d, 2
        jae     @@Broadcast
        mov     eax, [rdi + 24]
        test    eax, eax
        jz      @@CheckB
        kmovw   k3, eax
        vpandd  xmm2, xmm0, xmm16
        vpsubd  xmm3, xmm2, xmm17
        vpcmpud k1, xmm3, xmm18, 6
        vptestmd k2, xmm2, xmm2
        kandw   k1, k1, k2
        vptestmd k6, xmm0, xmm23
        kxorw   k6, k6, k2
        korw    k1, k1, k6
        kandw   k1, k1, k3
        kortestw k1, k1
        jnz     @@No
@@CheckB:
        mov     eax, [rdi + 28]
        test    eax, eax
        jz      @@Broadcast
        kmovw   k3, eax
        vpandd  xmm2, xmm1, xmm16
        vpsubd  xmm3, xmm2, xmm17
        vpcmpud k1, xmm3, xmm18, 6
        vptestmd k2, xmm2, xmm2
        kandw   k1, k1, k2
        vptestmd k6, xmm1, xmm23
        kxorw   k6, k6, k2
        korw    k1, k1, k6
        kandw   k1, k1, k3
        kortestw k1, k1
        jnz     @@No
@@Broadcast:
        mov     eax, [rdi + 16]
        cmp     eax, 4
        jae     @@Operands
        test    eax, eax
        jz      @@BroadcastX
        cmp     eax, 1
        je      @@BroadcastY
        cmp     eax, 2
        je      @@BroadcastZ
        vpshufd xmm1, xmm1, $FF
        jmp     @@Operands
@@BroadcastX:
        vpshufd xmm1, xmm1, $00
        jmp     @@Operands
@@BroadcastY:
        vpshufd xmm1, xmm1, $55
        jmp     @@Operands
@@BroadcastZ:
        vpshufd xmm1, xmm1, $AA
@@Operands:
        cmp     r8d, 7
        je      @@DirectAdd
        cmp     r8d, 2
        jae     @@Select
        mov     eax, [rdi + 20]
        cmp     eax, $F
        je      @@MulActive
        kmovw   k3, eax
  // vmovdqa32 xmm0{k3}{z}, xmm0; vmovdqa32 xmm1{k3}{z}, xmm1.
        db      $62, $F1, $7D, $8B, $6F, $C0
        db      $62, $F1, $7D, $8B, $6F, $C9
@@MulActive:
        vptestnmd k1, xmm0, xmm26
        vptestmd k2, xmm0, xmm16
        kandw   k1, k1, k2
        vptestmd k2, xmm1, xmm16
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
  // vmulps zmm0, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $C1
        jmp     @@Product
@@Lost:
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  xmm3, xmm1, 1
        vpandd  xmm3, xmm3, xmm1
        vpslld  xmm3, xmm3, 1
        vpternlogd xmm3, xmm1, xmm27, $08
        vptestmd k2, xmm3, xmm3
        kandw   k1, k1, k2
        vpmovm2d xmm4, k1
        db      $62, $F1, $7C, $78, $59, $C1
        vpaddd  xmm0, xmm0, xmm4
@@Product:
        test    r8d, r8d
        jz      @@MathFlags
        vmovdqa32 xmm1, xmm0
        vmovdqa32 xmm0, xmm25
        mov     eax, [rdi + 20]
        cmp     eax, $F
        je      @@AccActive
        kmovw   k3, eax
        db      $62, $F1, $7D, $8B, $6F, $C0
@@AccActive:
        vpandd  xmm2, xmm0, xmm16
        vpandd  xmm3, xmm1, xmm16
        vpcmpud k1, xmm2, xmm19, 6
        kortestw k1, k1
        jnz     @@No
@@ClipAdd:
        vpcmpud k1, xmm3, xmm2, 6
  // vblendmps xmm4{k1}, xmm0, xmm1; xmm0{k1}, xmm1, xmm0
        db      $62, $F2, $7D, $09, $65, $E1
        db      $62, $F2, $75, $09, $65, $C0
        vpsubd  xmm2, xmm2, xmm3
        vpabsd  xmm2, xmm2
        vpsrld  xmm1, xmm2, 23
        vpsllvd xmm3, xmm21, xmm1
        vpsrad  xmm3, xmm3, 8
        vpandd  xmm0, xmm0, xmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
@@MathFlags:
        mov     eax, [rdi + 20]
        kmovw   k3, eax
        vptestnmd k1, xmm0, xmm23
        vpmovd2m k2, xmm0
        kandw   k6, k1, k3
        kandw   k7, k2, k3
        korw    k4, k4, k6
        korw    k5, k5, k7
        jmp     @@Store
@@DirectAdd:
        mov     eax, [rdi + 20]
        cmp     eax, $F
        je      @@AddActive
        kmovw   k3, eax
        db      $62, $F1, $7D, $8B, $6F, $C0
        db      $62, $F1, $7D, $8B, $6F, $C9
@@AddActive:
        vpandd  xmm2, xmm0, xmm16
        vpandd  xmm3, xmm1, xmm16
        vpsubd  xmm4, xmm2, xmm31
        vpcmpud k1, xmm4, xmm30, 6
        vptestmd k2, xmm2, xmm2
        kandw   k1, k1, k2
        vpsubd  xmm4, xmm3, xmm31
        vpcmpud k3, xmm4, xmm30, 6
        vptestmd k2, xmm3, xmm3
        kandw   k3, k3, k2
        korw    k1, k1, k3
        kortestw k1, k1
        jnz     @@No
        vpcmpd  k1, xmm2, xmm24, 0
        vpmovm2d xmm4, k1
        vpternlogd xmm0, xmm4, xmm20, $B0
        vpcmpd  k1, xmm3, xmm24, 0
        vpmovm2d xmm4, k1
        vpternlogd xmm1, xmm4, xmm20, $B0
        jmp     @@ClipAdd
@@Select:
        vpsrad  xmm2, xmm0, 31
        vpsrld  xmm2, xmm2, 1
        vpxord  xmm0, xmm0, xmm2
        vpsrad  xmm2, xmm1, 31
        vpsrld  xmm2, xmm2, 1
        vpxord  xmm1, xmm1, xmm2
        cmp     r8d, 2
        je      @@Min
        vpmaxsd xmm0, xmm0, xmm1
        jmp     @@Restore
@@Min:
        vpminsd xmm0, xmm0, xmm1
@@Restore:
        vpsrad  xmm2, xmm0, 31
        vpsrld  xmm2, xmm2, 1
        vpxord  xmm0, xmm0, xmm2
        jmp     @@PlainStore
@@Itof:
        vcvtdq2ps xmm0, xmm0
        vmulps  xmm0, xmm0, xmm29
        jmp     @@PlainStore
@@Fixed:
        vpandd  xmm1, xmm0, xmm16
        vpcmpd  k1, xmm1, xmm24, 0
        vpcmpd  k2, xmm1, xmm28, 6
        vpmovm2d xmm2, k1
        vpmovm2d xmm1, k2
        vpsrad  xmm3, xmm0, 31
        vpxord  xmm3, xmm3, xmm23
        vpandd  xmm3, xmm3, xmm1
        vpord   xmm2, xmm2, xmm1
        vpandnd xmm2, xmm2, xmm0
        vcvttps2dq xmm0, xmm2
        vpord   xmm0, xmm0, xmm3
@@PlainStore:
        mov     eax, [rdi + 20]
        kmovw   k3, eax
@@Store:
        mov     eax, [rdi + 8]
        cmp     eax, -1
        je      @@Advance
        cmp     eax, 512
        jne     @@StoreVF
  // vmovdqa32 xmm25{k3}, xmm0 (private ACC remains in a volatile ZMM).
        db      $62, $61, $7D, $0B, $6F, $C8
        jmp     @@Advance
@@StoreVF:
  // vmovdqu32 [rbx + rax]{k3}, xmm0 (private masked VF write).
        db      $62, $F1, $7E, $0B, $7F, $04, $03
@@Advance:
        add     rdi, 32
        dec     r10d
        jnz     @@Next
        vmovdqu32 [rbx + 512], xmm25
        kmovw   eax, k4
        mov     [r9], ax
        kmovw   eax, k5
        mov     [r9 + 2], ax
        kmovw   eax, k6
        mov     [r9 + 4], ax
        kmovw   eax, k7
        mov     [r9 + 6], ax
        mov     eax, 1
        vzeroupper
        jmp     @@Done
@@No:
        xor     eax, eax
        vzeroupper
@@Done:
end;


// Execute immutable SSA versions, with up to four independent vectors
// per operation. A rejected wave has only touched the private register file.
function NumericalWaveRun(VF: PPS2Reg128; Terms: PPS2VUNumericalWave; Count: Integer; Flags: PPS2VUWideLoopFlags): Boolean;
asm
        .       PUSHNV RBX
        .       PUSHNV RDI
        mov     rbx, rcx
        mov     rdi, rdx
        mov     r10d, r8d
        lea     rdx, [rbx + 640]
        test    r10d, r10d
        jle     @@No
        vpbroadcastd zmm16, [rip + CExpMask]
        vpbroadcastd zmm17, [rip + CWideMulMin]
        vpbroadcastd zmm18, [rip + CWideMulSpan]
        vpbroadcastd zmm19, [rip + CWideAddMax]
        vpbroadcastd zmm21, [rip + CGuardSeed]
        vpbroadcastd zmm23, [rip + CAbsMask]
        vpxord  zmm24, zmm24, zmm24
        vpbroadcastd zmm26, [rip + CMantissa]
        vpbroadcastd zmm27, [rip + COddBits]
        vpbroadcastd zmm28, [rip + CWideFixedLast]
        vpbroadcastd zmm20, [rip + CSignMask]
        vpbroadcastd zmm29, [rip + CWideOneFloat]
        vpbroadcastd zmm30, [rip + CWideAddSpan]
        vpbroadcastd zmm31, [rip + CWideAddMin]
        kxorw   k4, k4, k4
        kxorw   k5, k5, k5
        kxorw   k6, k6, k6
        kxorw   k7, k7, k7
        mov     dword ptr [r9 + 4], 0
@@Next:
        mov     eax, [rdi + 0]
        test    dword ptr [rdi + 148], 1
        jnz     @@CommonA
        test    dword ptr [rdi + 148], 16
        jnz     @@LinearA
        vmovdqu32 xmm0, [rbx + rax]
        cmp     dword ptr [rdi + 152], 15
        je      @@PackedA
        mov     eax, [rdi + 4]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 1
        mov     eax, [rdi + 8]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 2
        mov     eax, [rdi + 12]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 3
        jmp     @@PackedA
@@CommonA:
        vbroadcasti32x4 zmm0, [rbx + rax]
        jmp     @@PackedA
@@LinearA:
        vmovdqu32 zmm0, [rbx + rax]
@@PackedA:
        mov     r8d, [rdi + 128]
        cmp     r8d, 4
        je      @@Fixed
        cmp     r8d, 5
        je      @@Copy
        cmp     r8d, 6
        je      @@Itof
        mov     eax, [rdi + 16]
        test    dword ptr [rdi + 148], 2
        jnz     @@CommonB
        test    dword ptr [rdi + 148], 32
        jnz     @@LinearB
        vmovdqu32 xmm1, [rbx + rax]
        cmp     dword ptr [rdi + 152], 15
        je      @@PackedB
        mov     eax, [rdi + 20]
        vinserti32x4 zmm1, zmm1, [rbx + rax], 1
        mov     eax, [rdi + 24]
        vinserti32x4 zmm1, zmm1, [rbx + rax], 2
        mov     eax, [rdi + 28]
        vinserti32x4 zmm1, zmm1, [rbx + rax], 3
        jmp     @@PackedB
@@CommonB:
        vbroadcasti32x4 zmm1, [rbx + rax]
        jmp     @@PackedB
@@LinearB:
        vmovdqu32 zmm1, [rbx + rax]
@@PackedB:
        cmp     r8d, 2
        jae     @@Broadcast
        mov     eax, [rdi + 132]
        test    eax, eax
        jz      @@CheckB
        kmovw   k3, eax
        vpandd  zmm2, zmm0, zmm16
        vpsubd  zmm3, zmm2, zmm17
        vpcmpud k1, zmm3, zmm18, 6
        vptestmd k2, zmm2, zmm2
        kandw   k1, k1, k2
        vptestmd k6, zmm0, zmm23
        kxorw   k6, k6, k2
        korw    k1, k1, k6
        kandw   k1, k1, k3
        kortestw k1, k1
        jnz     @@No
@@CheckB:
        mov     eax, [rdi + 136]
        test    eax, eax
        jz      @@Broadcast
        kmovw   k3, eax
        vpandd  zmm2, zmm1, zmm16
        vpsubd  zmm3, zmm2, zmm17
        vpcmpud k1, zmm3, zmm18, 6
        vptestmd k2, zmm2, zmm2
        kandw   k1, k1, k2
        vptestmd k6, zmm1, zmm23
        kxorw   k6, k6, k2
        korw    k1, k1, k6
        kandw   k1, k1, k3
        kortestw k1, k1
        jnz     @@No
@@Broadcast:
        test    dword ptr [rdi + 148], 8
        jz      @@Operands
        vmovdqu32 zmm2, [rdi + 64]
        vpermd  zmm1, zmm2, zmm1
@@Operands:
        cmp     r8d, 7
        je      @@DirectAdd
        cmp     r8d, 2
        jae     @@Select
        mov     eax, [rdi + 140]
        cmp     eax, [rdi + 152]
        je      @@MulActive
        kmovw   k3, eax
  // vmovdqa32 zmm0{k3}{z}, zmm0; vmovdqa32 zmm1{k3}{z}, zmm1.
        db      $62, $F1, $7D, $CB, $6F, $C0
        db      $62, $F1, $7D, $CB, $6F, $C9
@@MulActive:
        vptestnmd k1, zmm0, zmm26
        vptestmd k2, zmm0, zmm16
        kandw   k1, k1, k2
        vptestmd k2, zmm1, zmm16
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
  // vmulps zmm0, zmm0, zmm1, {rz-sae}
        db      $62, $F1, $7C, $78, $59, $C1
        jmp     @@Product
@@Lost:
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  zmm3, zmm1, 1
        vpandd  zmm3, zmm3, zmm1
        vpslld  zmm3, zmm3, 1
        vpternlogd zmm3, zmm1, zmm27, $08
        vptestmd k2, zmm3, zmm3
        kandw   k1, k1, k2
        vpmovm2d zmm4, k1
        db      $62, $F1, $7C, $78, $59, $C1
        vpaddd  zmm0, zmm0, zmm4
@@Product:
        test    r8d, r8d
        jz      @@MathFlags
        vmovdqa32 zmm1, zmm0
        mov     eax, [rdi + 32]
        test    dword ptr [rdi + 148], 4
        jnz     @@CommonACC
        test    dword ptr [rdi + 148], 64
        jnz     @@LinearACC
        vmovdqu32 xmm0, [rbx + rax]
        cmp     dword ptr [rdi + 152], 15
        je      @@PackedACC
        mov     eax, [rdi + 36]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 1
        mov     eax, [rdi + 40]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 2
        mov     eax, [rdi + 44]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 3
        jmp     @@PackedACC
@@CommonACC:
        vbroadcasti32x4 zmm0, [rbx + rax]
        jmp     @@PackedACC
@@LinearACC:
        vmovdqu32 zmm0, [rbx + rax]
@@PackedACC:
        mov     eax, [rdi + 140]
        cmp     eax, [rdi + 152]
        je      @@AccActive
        kmovw   k3, eax
        db      $62, $F1, $7D, $CB, $6F, $C0
@@AccActive:
        vpandd  zmm2, zmm0, zmm16
        vpandd  zmm3, zmm1, zmm16
        vpcmpud k1, zmm2, zmm19, 6
        kortestw k1, k1
        jnz     @@No
@@ClipAdd:
        vpcmpud k1, zmm3, zmm2, 6
  // vblendmps zmm4{k1}, zmm0, zmm1; zmm0{k1}, zmm1, zmm0
        db      $62, $F2, $7D, $49, $65, $E1
        db      $62, $F2, $75, $49, $65, $C0
        vpsubd  zmm2, zmm2, zmm3
        vpabsd  zmm2, zmm2
        vpsrld  zmm1, zmm2, 23
        vpsllvd zmm3, zmm21, zmm1
        vpsrad  zmm3, zmm3, 8
        vpandd  zmm0, zmm0, zmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
@@MathFlags:
        mov     eax, [rdi + 140]
        kmovw   k3, eax
        vptestnmd k1, zmm0, zmm23
        vpmovd2m k2, zmm0
        kandw   k6, k1, k3
        kandw   k7, k2, k3
        korw    k4, k4, k6
        korw    k5, k5, k7
        mov     ecx, [rdi + 144]
        cmp     ecx, -1
        je      @@Store
        kmovw   eax, k6
        shr     eax, cl
        and     eax, 15
        mov     [r9 + 4], ax
        kmovw   eax, k7
        shr     eax, cl
        and     eax, 15
        mov     [r9 + 6], ax
        jmp     @@Store
@@DirectAdd:
        mov     eax, [rdi + 140]
        cmp     eax, [rdi + 152]
        je      @@AddActive
        kmovw   k3, eax
        db      $62, $F1, $7D, $CB, $6F, $C0
        db      $62, $F1, $7D, $CB, $6F, $C9
@@AddActive:
        vpandd  zmm2, zmm0, zmm16
        vpandd  zmm3, zmm1, zmm16
        vpsubd  zmm4, zmm2, zmm31
        vpcmpud k1, zmm4, zmm30, 6
        vptestmd k2, zmm2, zmm2
        kandw   k1, k1, k2
        vpsubd  zmm4, zmm3, zmm31
        vpcmpud k3, zmm4, zmm30, 6
        vptestmd k2, zmm3, zmm3
        kandw   k3, k3, k2
        korw    k1, k1, k3
        kortestw k1, k1
        jnz     @@No
        vpcmpd  k1, zmm2, zmm24, 0
        vpmovm2d zmm4, k1
        vpternlogd zmm0, zmm4, zmm20, $B0
        vpcmpd  k1, zmm3, zmm24, 0
        vpmovm2d zmm4, k1
        vpternlogd zmm1, zmm4, zmm20, $B0
        jmp     @@ClipAdd
@@Select:
        vpsrad  zmm2, zmm0, 31
        vpsrld  zmm2, zmm2, 1
        vpxord  zmm0, zmm0, zmm2
        vpsrad  zmm2, zmm1, 31
        vpsrld  zmm2, zmm2, 1
        vpxord  zmm1, zmm1, zmm2
        cmp     r8d, 2
        je      @@Min
        vpmaxsd zmm0, zmm0, zmm1
        jmp     @@Restore
@@Min:
        vpminsd zmm0, zmm0, zmm1
@@Restore:
        vpsrad  zmm2, zmm0, 31
        vpsrld  zmm2, zmm2, 1
        vpxord  zmm0, zmm0, zmm2
        jmp     @@PlainStore
@@Itof:
        vcvtdq2ps zmm0, zmm0
        vmulps  zmm0, zmm0, zmm29
        jmp     @@PlainStore
@@Fixed:
        vpandd  zmm1, zmm0, zmm16
        vpcmpd  k1, zmm1, zmm24, 0
        vpcmpd  k2, zmm1, zmm28, 6
        vpmovm2d zmm2, k1
        vpmovm2d zmm1, k2
        vpsrad  zmm3, zmm0, 31
        vpxord  zmm3, zmm3, zmm23
        vpandd  zmm3, zmm3, zmm1
        vpord   zmm2, zmm2, zmm1
        vpandnd zmm2, zmm2, zmm0
        vcvttps2dq zmm0, zmm2
        vpord   zmm0, zmm0, zmm3
        jmp     @@PlainStore
@@Copy:
        test    dword ptr [rdi + 148], 8
        jz      @@PlainStore
        vmovdqu32 zmm2, [rdi + 64]
        vpermd  zmm0, zmm2, zmm0
@@PlainStore:
@@Store:
        cmp     dword ptr [rdi + 156], 0
        je      @@Write
        vmovdqa32 zmm1, zmm0
        mov     eax, [rdi + 48]
        vmovdqu32 xmm0, [rbx + rax]
        cmp     dword ptr [rdi + 152], 15
        je      @@Previous
        mov     eax, [rdi + 52]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 1
        mov     eax, [rdi + 56]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 2
        mov     eax, [rdi + 60]
        vinserti32x4 zmm0, zmm0, [rbx + rax], 3
@@Previous:
        mov     eax, [rdi + 140]
        kmovw   k3, eax
  // vmovdqa32 zmm0{k3}, zmm1: preserve the previous inactive fields.
        db      $62, $F1, $7D, $4B, $6F, $C1
@@Write:
        vmovdqu32 [rdx], zmm0
        add     rdx, 64
        add     rdi, 160
        dec     r10d
        jnz     @@Next
        kmovw   eax, k4
        mov     ecx, eax
        shr     ecx, 8
        or      eax, ecx
        mov     ecx, eax
        shr     ecx, 4
        or      eax, ecx
        and     eax, 15
        mov     [r9], ax
        kmovw   eax, k5
        mov     ecx, eax
        shr     ecx, 8
        or      eax, ecx
        mov     ecx, eax
        shr     ecx, 4
        or      eax, ecx
        and     eax, 15
        mov     [r9 + 2], ax
        mov     eax, 1
        vzeroupper
        jmp     @@Done
@@No:
        xor     eax, eax
        vzeroupper
@@Done:
end;

// Four independent vectors supply their raw sign and exact signed-zero
// masks in one pair of integer tests. Pack both original retirement orders.
procedure VertexFlagWords(Values: PPS2Reg128; Flags: PCardinal; Count: Integer);
asm
        .       NOFRAME
        vpbroadcastd zmm16, [rip + CAbsMask]
        vmovdqu xmm4, [rip + CVertexFlagReverse]
        vmovdqu xmm5, [rip + CVertexFlagShift]
@@Next:
        vmovdqu32 zmm0, [rcx]
        vptestnmd k1, zmm0, zmm16
        vpmovd2m k2, zmm0
        kmovw eax, k1
        kmovw r9d, k2
        vpbroadcastd xmm0, eax
        vpbroadcastd xmm1, r9d
        vpsrlvd xmm0, xmm0, xmm5
        vpsrlvd xmm1, xmm1, xmm5
        vpand xmm0, xmm0, [rip + CVertexFlagNibble]
        vpand xmm1, xmm1, [rip + CVertexFlagNibble]
        vpshufb xmm2, xmm4, xmm0
        vpshufb xmm3, xmm4, xmm1
        vpslld xmm1, xmm1, 4
        vpslld xmm3, xmm3, 4
        vpor xmm0, xmm0, xmm1
        vpor xmm2, xmm2, xmm3
        vpslld xmm2, xmm2, 8
        vpor xmm0, xmm0, xmm2
        vmovdqu [rdx], xmm0
        add rcx, 64
        add rdx, 16
        sub r8d, 4
        jnz @@Next
        vzeroupper
end;

// The complete four-vertex numerical graph. Keep the color results, the
// common accumulator and the four Q values packed until their consumers.
// Only the original active fields are observed by the paired commits.
function VertexBatchRun(Input: PPS2VUVertexSources; Outputs: PPS2Reg128; PreviousQ: Cardinal): Boolean;
asm
        .       NOFRAME
        mov     rax, [rcx + 88]             // ADDACC source
        mov     r9, [rcx]                   // A
        mov     r10, [rcx + 8]             // B
        mov     r11, [rcx + 16]            // color0
        vpbroadcastd zmm16, [rip + CExpMask]
        vpbroadcastd zmm17, [rip + MaddRangeMin]
        vpbroadcastd zmm18, [rip + MaddRangeWidth]
        vpbroadcastd zmm19, [rip + CWideAddMax]
        vpbroadcastd zmm21, [rip + CGuardSeed]
        vpbroadcastd zmm23, [rip + CAbsMask]
        vpbroadcastd zmm26, [rip + CMantissa]
        vpbroadcastd zmm27, [rip + COddBits]

        // The four original ADDACC.xyz results are the same. Adding
        // VF0.xyz turns both signed zeros and denormals into positive zero.
        vmovdqu xmm0, [rax]
        vpxor   xmm2, xmm2, xmm2
        vpand   xmm1, xmm0, [rip + CExpMask]
        vpcmpeqd xmm1, xmm1, xmm2
        vpandn  xmm0, xmm1, xmm0
        vpblendd xmm0, xmm0, xmm2, 8
        vshufi32x4 zmm31, zmm0, zmm0, $00
        vmovdqu32 [rdx], xmm0
        vmovdqu32 [rdx + 96], xmm0
        vmovdqu32 [rdx + 176], xmm0
        vmovdqu32 [rdx + 224], xmm0

        // [A, A, color0, color1] * [B, B, A, A]. Keep the operand
        // order for Booth, then broadcast the rounded MULA as ACC.
        mov     rax, [rcx + 24]            // color1
        vbroadcasti32x4 zmm0, [r9]
        vbroadcasti32x4 zmm1, [r10]
        vshufi32x4 zmm1, zmm1, zmm0, $00
        vinserti32x4 zmm0, zmm0, [r11], 2
        vinserti32x4 zmm0, zmm0, [rax], 3
        call    @@Product
        test    eax, eax
        jz      @@No
        vmovdqu32 [rdx + 48], xmm0
        vshufi32x4 zmm25, zmm0, zmm0, $00
        vshufi32x4 zmm0, zmm0, zmm0, $EE
        call    @@Add
        test    eax, eax
        jz      @@No
        vmovdqu32 [rdx + 64], ymm0
        vmovdqa32 zmm29, zmm0

        // Two MULw.x results: only the selected field enters the product.
        vpshufd zmm1, zmm0, $FF
        mov     rax, [rcx + 32]            // scale
        vbroadcasti32x4 zmm0, [rax]
        mov     eax, $11
        kmovw   k3, eax
  // vmovdqa32 zmm0{k3}{z}, zmm0; vmovdqa32 zmm1{k3}{z}, zmm1.
        db      $62, $F1, $7D, $CB, $6F, $C0
        db      $62, $F1, $7D, $CB, $6F, $C9
        call    @@Product
        test    eax, eax
        jz      @@No
        vmovdqu32 [rdx + 144], ymm0
        vpshufd zmm1, zmm29, $AA
        vpunpckldq zmm30, zmm0, zmm1

        // Four independently rounded MADDq.xyz results, sharing the
        // normalized ADDACC value. The Q values are already exact.
        mov     rax, [rcx + 80]            // staged quotients
        mov     r9, [rcx + 56]             // projection0
        mov     r10, [rcx + 64]            // projection1
        mov     r11, [rcx + 72]            // first two matrix results
        vmovq   xmm1, [rax]
        vpinsrd xmm1, xmm1, [rax + 8], 2
        vpslldq xmm1, xmm1, 4
        vpinsrd xmm1, xmm1, r8d, 0
        vmovdqu32 zmm2, [rip + CVertexQuotientShuffle]
        vpermd  zmm28, zmm2, zmm1
        vmovdqu32 xmm0, [r9]
        vinserti32x4 zmm0, zmm0, [r10], 1
        vinserti64x4 zmm0, zmm0, [r11], 1
        vmovdqa32 zmm1, zmm28
        vmovdqa32 zmm25, zmm31
        mov     eax, $7777
        kmovw   k3, eax
        db      $62, $F1, $7D, $CB, $6F, $C0
        db      $62, $F1, $7D, $CB, $6F, $C9
        call    @@Madd
        test    eax, eax
        jz      @@No
        vmovdqu32 [rdx + 16], xmm0
        vextracti32x4 [rdx + 112], zmm0, 1
        vextracti32x4 [rdx + 192], zmm0, 2
        vextracti32x4 [rdx + 240], zmm0, 3

        // The original MR32 writes Z=1,W=0 from canonical VF0. The last
        // coordinate's Y came from color0.Z before the masked scale write.
        mov     r9, [rcx + 40]             // coordinates0
        mov     r10, [rcx + 48]            // coordinates1
        vmovdqu32 xmm0, [r9]
        vinserti32x4 zmm0, zmm0, [r10], 1
        vinserti32x4 zmm0, zmm0, xmm29, 2
        vinserti32x4 zmm0, zmm0, xmm30, 3
        vpbroadcastd zmm2, [rip + CWideOneFloat]
        mov     eax, $4444
        kmovw   k3, eax
  // vmovdqa32 zmm0{k3}, zmm2.
        db      $62, $F1, $7D, $4B, $6F, $C2
        vmovdqa32 zmm1, zmm28
        mov     eax, $7777
        kmovw   k3, eax
        db      $62, $F1, $7D, $CB, $6F, $C0
        db      $62, $F1, $7D, $CB, $6F, $C9
        call    @@Product
        test    eax, eax
        jz      @@No
        vmovdqu32 [rdx + 32], xmm0
        vextracti32x4 [rdx + 128], zmm0, 1
        vextracti32x4 [rdx + 208], zmm0, 2
        vextracti32x4 [rdx + 256], zmm0, 3
        mov     eax, 1
        jmp     @@Done

        // Same certified range and Booth product as NumericalWaveRun.
        // Inactive lanes have already been replaced with positive zero.
@@Product:
  // vmulps zmm5, zmm0, zmm1, {rz-sae}. Check both full magnitudes
  // in parallel: signed zero or exponent 96..189, never a denormal.
        db      $62, $F1, $7C, $78, $59, $E9
        vpandd  zmm2, zmm0, zmm23
        vpandd  zmm3, zmm1, zmm23
        vptestmd k1, zmm2, zmm2
        vptestmd k2, zmm3, zmm3
        vpsubd  zmm2, zmm2, zmm17
        vpsubd  zmm3, zmm3, zmm17
        vpcmpud k4, zmm2, zmm18, 6
        vpcmpud k5, zmm3, zmm18, 6
        vptestnmd k6, zmm0, zmm26
        kandw   k4, k4, k1
        kandw   k5, k5, k2
        kortestw k4, k5
        jnz     @@MathNo
        kandw   k1, k1, k2
        kandw   k1, k1, k6
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
        vmovdqa32 zmm0, zmm5
        mov     eax, 1
        ret
@@Lost:
        cmp     byte ptr [rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  zmm3, zmm1, 1
        vpslld  zmm4, zmm1, 2
        vpternlogd zmm3, zmm4, zmm1, $2A
        vptestmd k2, zmm3, zmm27
        kandw   k1, k1, k2
        vpmovm2d zmm4, k1
        vpaddd  zmm0, zmm5, zmm4
        mov     eax, 1
        ret

        // ACC and the independently truncated product use the original
        // guard-bit clipping, never fused or host round-to-nearest math.
@@Madd:
        call    @@Product
        test    eax, eax
        jz      @@MathNo
@@Add:
        vmovdqa32 zmm1, zmm0
        vmovdqa32 zmm0, zmm25
        vpandd  zmm2, zmm0, zmm16
        vpandd  zmm3, zmm1, zmm16
        vpcmpud k1, zmm2, zmm19, 6
        kortestw k1, k1
        jnz     @@MathNo
        vpcmpud k1, zmm3, zmm2, 6
  // vblendmps zmm4{k1}, zmm0, zmm1; zmm0{k1}, zmm1, zmm0.
        db      $62, $F2, $7D, $49, $65, $E1
        db      $62, $F2, $75, $49, $65, $C0
        vpsubd  zmm2, zmm2, zmm3
        vpabsd  zmm2, zmm2
        vpsrld  zmm1, zmm2, 23
        vpsllvd zmm3, zmm21, zmm1
        vpsrad  zmm3, zmm3, 8
        vpandd  zmm0, zmm0, zmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}.
        db      $62, $F1, $5C, $78, $58, $C0
        mov     eax, 1
        ret
@@MathNo:
        xor     eax, eax
        ret
@@No:
        xor     eax, eax
@@Done:
        vzeroupper
end;


// First/Rest encode up to eight pairs of 5-bit VF indices in order. The
// broadcast lane is Rest[57:56], count Rest[63:60]. The caller has proved
// the same canonical input range as MaddRegistersRangeRN512. Keep all
// results private until every ACC addition takes that routine's SAE path.
function MaddRangeRun(VF, ACC: PPS2Reg128; First, Rest: UInt64): NativeUInt;
asm
        .       SAVENV XMM6
        mov     r10, r9
        shr     r10, 60
        cmp     r10d, 3
        jb      @@No
        cmp     r10d, 8
        ja      @@No
        mov     r11, r9
        shr     r11, 56
        and     r11d, 3
        shl     r11d, 2
        vmovdqu xmm6, [rdx]
        kxorw   k4, k4, k4
@@Next:
        mov     eax, r8d
        and     eax, 31
        shl     eax, 4
        vmovdqu xmm0, [rcx + rax]
        mov     eax, r8d
        shr     eax, 5
        and     eax, 31
        shl     eax, 4
        add     eax, r11d
        vpbroadcastd xmm1, [rcx + rax]
        shrd    r8, r9, 10
        shr     r9, 10
        vptestnmd k1, xmm0, [rip + CMantissa]
        vptestmd k2, xmm0, [rip + CExpMask]
        kandw   k1, k1, k2
        vptestmd k2, xmm1, [rip + CExpMask]
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@Lost

@@Plain:
  // vmulps zmm0, zmm0, zmm1, {rz-sae} (the assembler omits the rounding).
        db      $62, $F1, $7C, $78, $59, $C1
        jmp     @@Add

@@Lost:
  // (MulLostBitLanes with mask registers; the range is checked above.)
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
        vpslld  xmm3, xmm1, 1
        vpand   xmm3, xmm3, xmm1
        vpslld  xmm3, xmm3, 1                 // where bits 2I and 2I-1 are both set
        vpternlogd xmm3, xmm1, [rip + COddBits], $08  // B and not that, odd bits 1..15
        vptestmd k2, xmm3, xmm3              // a negative digit
        kandw   k1, k1, k2
        vpmovm2d xmm4, k1
        db      $62, $F1, $7C, $78, $59, $C1
        vpaddd  xmm0, xmm0, xmm4
        jmp     @@Add

@@Add:
        vmovdqa xmm1, xmm0
        vmovdqa xmm0, xmm6
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpud k1, xmm2, [rip + C253Field], 6
        kortestw k1, k1
        jnz     @@No
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm4, xmm2, xmm5
        vpternlogd xmm0, xmm4, [rip + CSignMask], $B0
  // Different exponents order the magnitudes. Equal ones do not shift
  // either operand, so their order does not affect the guard-bit sum.
        vpcmpud k1, xmm3, xmm2, 6
  // vblendmps xmm4{k1}, xmm0, xmm1 (L); xmm0{k1}, xmm1, xmm0 (S).
        db      $62, $F2, $7D, $09, $65, $E1
        db      $62, $F2, $75, $09, $65, $C0
        vpsubd  xmm2, xmm2, xmm3
        vpabsd  xmm2, xmm2
        vpsrld  xmm1, xmm2, 23
        vmovdqu xmm3, [rip + CGuardSeed]
        vpsllvd xmm3, xmm3, xmm1
        vpsrad  xmm3, xmm3, 8
        vpand   xmm0, xmm0, xmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        vmovdqa xmm6, xmm0
  // Only lazy full-field flags are admitted. The original two rounded
  // operations return no O/U on these paths; preserve raw sign and zero.
        vptestnmd k1, xmm0, [rip + CAbsMask]
        vpmovd2m k2, xmm0
        kshiftlw k2, k2, 4
        korw    k1, k1, k2
        korw    k4, k4, k1
        dec     r10d
        jnz     @@Next
        vmovdqu [rdx], xmm6
        kmovw   eax, k4
        vzeroupper
        jmp     @@Done
@@No:
        mov     eax, $FFFFFFFF
        vzeroupper
@@Done:
end;


// Each selected vector is unchanged from here through its certified uses.
// Zero must already be canonical: signed subnormals take the original route.
function MaddRangeInputs(VF: PPS2Reg128; Registers: Cardinal): Boolean;
asm
        .       NOFRAME
        test    edx, edx
        jz      @@Yes
        vmovdqu xmm2, [rip + MaddRangeMin]
        vmovdqu xmm3, [rip + MaddRangeWidth]
        vmovdqu xmm4, [rip + CAbsMask]
@@Next:
        bsf     eax, edx
        btr     edx, eax
        shl     eax, 4
        vpand   xmm0, xmm4, [rcx + rax]
        vptestmd k1, xmm0, xmm0
        vpsubd  xmm0, xmm0, xmm2
        vpcmpud k2, xmm0, xmm3, 6
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@No
        test    edx, edx
        jnz     @@Next
        vzeroupper
@@Yes:
        mov     eax, 1
        ret
@@No:
        vzeroupper
        xor     eax, eax
end;


// The same integer predicate as MaddRangeInputs, retaining the validity of
// each selected register instead of stopping at the first refusal.
function MaddRangeValidMask(VF: PPS2Reg128; Registers: Cardinal): Cardinal;
asm
        .       NOFRAME
        // Start with every requested register. Only groups with an
        // invalid lane need to reduce the lane mask to register bits.
        mov     r8d, edx
        test    edx, edx
        jz      @@Done
        mov     eax, edx
        shr     eax, 1
        test    eax, edx
        jnz     @@Grouped
        vmovdqu xmm2, [rip + MaddRangeMin]
        vmovdqu xmm3, [rip + MaddRangeWidth]
        vmovdqu xmm4, [rip + CAbsMask]
@@Next:
        bsf     eax, edx
        btr     edx, eax
        mov     r9d, eax
        shl     eax, 4
        vpand   xmm0, xmm4, [rcx + rax]
        vptestmd k1, xmm0, xmm0
        vpsubd  xmm0, xmm0, xmm2
        vpcmpud k2, xmm0, xmm3, 6
        kandw   k1, k1, k2
        kortestw k1, k1
        jz      @@Skip
        btr     r8d, r9d
@@Skip:
        test    edx, edx
        jnz     @@Next
        vzeroupper
@@Done:
        mov     eax, r8d
        ret

@@Grouped:
        // The lowest selected bit starts a contiguous group of one, two
        // or four actual registers. Unselected guest registers are not read.
        mov     r10, rcx
        vpbroadcastd zmm2, [rip + MaddRangeMin]
        vpbroadcastd zmm3, [rip + MaddRangeWidth]
        vpbroadcastd zmm4, [rip + CAbsMask]
@@GroupNext:
        bsf     ecx, edx
        mov     eax, edx
        shr     eax, cl
        and     eax, 15
        cmp     eax, 15
        je      @@Four
        test    al, 2
        jnz     @@Two
        btr     edx, ecx
        mov     eax, ecx
        shl     eax, 4
        vpand   xmm0, xmm4, [r10 + rax]
        vptestmd k1, xmm0, xmm0
        vpsubd  xmm0, xmm0, xmm2
        vpcmpud k2, xmm0, xmm3, 6
        kandw   k1, k1, k2
        kortestw k1, k1
        jz      @@GroupTail
        btr     r8d, ecx
        jmp     @@GroupTail
@@Four:
        mov     r9d, 15
        mov     eax, ecx
        shl     eax, 4
        vpandd  zmm0, zmm4, [r10 + rax]
        vptestmd k1, zmm0, zmm0
        vpsubd  zmm0, zmm0, zmm2
        vpcmpud k2, zmm0, zmm3, 6
        kandw   k1, k1, k2
        jmp     @@GroupMask
@@Two:
        mov     r9d, 3
        mov     eax, ecx
        shl     eax, 4
        vpand   ymm0, ymm4, [r10 + rax]
        vptestmd k1, ymm0, ymm0
        vpsubd  ymm0, ymm0, ymm2
        vpcmpud k2, ymm0, ymm3, 6
        kandw   k1, k1, k2
@@GroupMask:
        mov     r11d, r9d
        shl     r11d, cl
        not     r11d
        and     edx, r11d
        kortestw k1, k1
        jnz     @@Invalid
@@GroupTail:
        test    edx, edx
        jnz     @@GroupNext
        vzeroupper
        mov     eax, r8d
        ret

@@Invalid:
        // Reduce each group's four invalid lanes to one register bit.
        // After the nibble OR, multiply places bits 0,4,8,12 at 9..12.
        kmovw   eax, k1
        mov     r11d, eax
        shr     r11d, 2
        or      eax, r11d
        mov     r11d, eax
        shr     r11d, 1
        or      eax, r11d
        and     eax, $1111
        imul    eax, eax, $249
        shr     eax, 9
        and     eax, r9d
        shl     eax, cl
        xor     r8d, eax
        jmp     @@GroupTail
end;

function RegisterMsubExactCached(Context: Pointer): NativeUInt;
asm
        .       PARAMS 1
        .       PUSHNV RBX
        .       SAVENV XMM6
        vmovdqa xmm6, xmm2
        call    RegisterMulExact
        mov     ebx, eax
        vxorps  xmm0, xmm0, [rip + CSignMask]
        vmovdqa xmm1, xmm0
        vmovdqa xmm0, xmm6
        call    RegisterAddExact
        OR      eax, ebx
end;

function RegisterMsubExact(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vmovdqu xmm2, [rcx]
        jmp     RegisterMsubExactCached
end;

function MsubRegistersCachedRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
  // xmm2 is the exact live ACC. The product uses xmm2 itself.
        vmovdqa32 xmm16, xmm2
  // vmulps zmm5, zmm0, zmm1, {rz-sae}. Keep both raw operands for
  // the exact fallback. A zero exponent needs only the product sign.
        db      $62, $F1, $7C, $78, $59, $E9
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpmaxud xmm4, xmm2, xmm3
        vpcmpud k1, xmm4, [rip + CExpMask], 0  // an exponent 255
        vpminud xmm4, xmm2, xmm3
        vptestmd k2, xmm4, xmm4               // both inputs nonzero
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + CProductExpMin]
        vpcmpud k3, xmm2, [rip + CRegisterExpWidth], 6
        vptestnmd k4, xmm0, [rip + CMantissa]
        kandw   k3, k3, k2
        kortestw k1, k3
        jnz     @@No
        vpmovm2d xmm4, k2
        vpternlogd xmm5, xmm4, [rip + CSignMask], $E0
        vmovdqa xmm0, xmm5
        kandw   k1, k4, k2
        kortestw k1, k1
        jnz     @@Lost
@@Plain:
        jmp     @@Add

@@Lost:
  // (MulLostBitLanes with mask registers; the range is checked above.)
        cmp     byte ptr[rip + PS2MulLostBit], 0
        je      @@Plain
  // Negative Booth digits: odd bits of B except where both preceding
  // bits are set. The two shifts are independent of each other.
        vpslld  xmm3, xmm1, 1
        vpslld  xmm4, xmm1, 2
        vpternlogd xmm3, xmm4, xmm1, $2A
        vptestmd k2, xmm3, [rip + COddBits]
        kandw   k1, k1, k2
        vpmovm2d xmm4, k1
        vpaddd  xmm0, xmm0, xmm4
        jmp     @@Add

@@No:
        vmovdqa32 xmm2, xmm16
        vzeroupper
        jmp     RegisterMsubExactCached

@@Add:
        vxorps  xmm0, xmm0, [rip + CSignMask]
        vmovdqa xmm1, xmm0
        vmovdqa32 xmm0, xmm16
  // The product is canonical zero or normal, with exponent 64..253. Even
  // when ACC is tiny, a nonzero sum cannot underflow: either the product
  // bounds cancellation, or it is zero and the sum is ACC itself. Only an
  // ACC exponent above 253 needs the general adder.
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpud k1, xmm2, [rip + C253Field], 6
        kortestw k1, k1
        jnz     @@AddSlow
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm4, xmm2, xmm5
        vpternlogd xmm0, xmm4, [rip + CSignMask], $B0
  // Different exponents order the magnitudes. Equal ones do not shift
  // either operand, so their order does not affect the guard-bit sum.
        vpcmpud k1, xmm3, xmm2, 6
  // vblendmps xmm4{k1}, xmm0, xmm1 (L); xmm0{k1}, xmm1, xmm0 (S).
        db      $62, $F2, $7D, $09, $65, $E1
        db      $62, $F2, $75, $09, $65, $C0
        vpsubd  xmm2, xmm2, xmm3
        vpabsd  xmm2, xmm2
        vpsrld  xmm1, xmm2, 23
        vmovdqu xmm3, [rip + CGuardSeed]
        vpsllvd xmm3, xmm3, xmm1
        vpsrad  xmm3, xmm3, 8
        vpand   xmm0, xmm0, xmm3
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        XOR     eax, eax
        vzeroupper
        ret

@@AddSlow:
        vzeroupper
        jmp     RegisterAddExact
end;

function MsubRegistersRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vmovdqu xmm2, [rcx]
        jmp     MsubRegistersCachedRN512
end;

function MinRegisters(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        movdqa  xmm2, xmm0
        psrad   xmm2, 31
        psrld   xmm2, 1
        pxor    xmm0, xmm2                    // signed PS2FloatKey(A)
        movdqa  xmm2, xmm1
        psrad   xmm2, 31
        psrld   xmm2, 1
        pxor    xmm1, xmm2                    // signed PS2FloatKey(B)
        pminsd  xmm0, xmm1
        movdqa  xmm2, xmm0
        psrad   xmm2, 31
        psrld   xmm2, 1
        pxor    xmm0, xmm2                    // same involution restores the raw value
        XOR     eax, eax
        ret
end;

function MaxRegisters(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        movdqa  xmm2, xmm0
        psrad   xmm2, 31
        psrld   xmm2, 1
        pxor    xmm0, xmm2
        movdqa  xmm2, xmm1
        psrad   xmm2, 31
        psrld   xmm2, 1
        pxor    xmm1, xmm2
        pmaxsd  xmm0, xmm1
        movdqa  xmm2, xmm0
        psrad   xmm2, 31
        psrld   xmm2, 1
        pxor    xmm0, xmm2
        XOR     eax, eax
        ret
end;

function MulRegisters(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        stmxcsr [rsp + 8]
        mov     eax, [rsp + 8]
        AND     eax, $6000
        cmp     eax, $6000
        jne     @@No
        jmp     MulRegistersRZ

@@No:
        jmp     RegisterMulExact
end;

function AddRegisters(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        stmxcsr [rsp + 8]
        mov     eax, [rsp + 8]
        AND     eax, $6000
        cmp     eax, $6000
        jne     @@No
        jmp     AddRegistersRZ

@@No:
        jmp     RegisterAddExact
end;

function RegisterMulExact(Context: Pointer): NativeUInt;
asm
        .       SAVENV XMM6
        .       SAVENV XMM7
        .       SAVENV XMM8
        .       SAVENV XMM9
        .       SAVENV XMM10
  // (The lanes losing the multiplier's bit, from A and B as they come.)
        call    MulLostBitLanes
        vmovdqa xmm10, xmm4
        vpxor   xmm9, xmm9, xmm9
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpcmpeqd xmm4, xmm2, xmm9
        vpcmpeqd xmm6, xmm3, xmm9
        vpor    xmm4, xmm4, xmm6
        vpxor   xmm5, xmm0, xmm1
        vpand   xmm5, xmm5, [rip + CSignMask]
        vpand   xmm0, xmm0, [rip + CMantissa]
        vpand   xmm1, xmm1, [rip + CMantissa]
        vpor    xmm0, xmm0, [rip + CHidden]
        vpor    xmm1, xmm1, [rip + CHidden]
        vpmuludq xmm6, xmm0, xmm1
        vpsrldq xmm0, xmm0, 4
        vpsrldq xmm1, xmm1, 4
        vpmuludq xmm0, xmm0, xmm1
        vpsrlq  xmm7, xmm6, 47
        vpsrlq  xmm1, xmm0, 47
        vpaddq  xmm8, xmm7, [rip + CShift23]
        vpaddq  xmm9, xmm1, [rip + CShift23]
        vpsrlvq xmm6, xmm6, xmm8
        vpsrlvq xmm0, xmm0, xmm9
        vpsllq  xmm0, xmm0, 32
        vpor    xmm6, xmm6, xmm0
        vpsllq  xmm1, xmm1, 32
        vpor    xmm7, xmm7, xmm1
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]
        vpaddd  xmm2, xmm2, xmm7
        vpand   xmm6, xmm6, [rip + CMantissa]
        vpslld  xmm3, xmm2, 23
        vpor    xmm6, xmm6, xmm3
        vpcmpgtd xmm7, xmm2, [rip + C255]
        vmovdqu xmm8, [rip + COne]
        vpcmpgtd xmm8, xmm8, xmm2
        vpand   xmm0, xmm7, [rip + CAbsMask]
        vpandn  xmm1, xmm7, xmm6
        vpor    xmm6, xmm0, xmm1
        vpor    xmm9, xmm8, xmm4
        vpandn  xmm6, xmm9, xmm6
        vpor    xmm6, xmm6, xmm5
  // One unit less where the bit is lost and the product is in range.
        vpor    xmm3, xmm7, xmm8
        vpandn  xmm10, xmm3, xmm10
        vpaddd  xmm6, xmm6, xmm10
        vpandn  xmm7, xmm4, xmm7
        vpandn  xmm8, xmm4, xmm8
        vmovdqa xmm0, xmm6
        vpshufd xmm7, xmm7, $1B
        vpshufd xmm8, xmm8, $1B
        vmovmskps eax, xmm7
        vmovmskps edx, xmm8
        SHL     eax, 12
        SHL     edx, 8
        OR      eax, edx
        vzeroupper
end;

function RegisterAddExact(Context: Pointer): NativeUInt;
asm
        .       SAVENV XMM6
        .       SAVENV XMM7
        .       SAVENV XMM8
        .       SAVENV XMM9
        .       SAVENV XMM10
        vpand   xmm2, xmm0, [rip + CAbsMask]
        vpand   xmm3, xmm1, [rip + CAbsMask]
        vpcmpgtd xmm3, xmm3, xmm2
        vpxor   xmm4, xmm0, xmm1
        vpsrad  xmm4, xmm4, 31
        vpand   xmm5, xmm3, xmm1
        vpandn  xmm6, xmm3, xmm0
        vpor    xmm5, xmm5, xmm6
        vpand   xmm6, xmm3, xmm0
        vpandn  xmm3, xmm3, xmm1
        vpor    xmm6, xmm6, xmm3
        vmovdqa xmm2, xmm0                 // original A; original B stays in xmm1
        vpslld  xmm7, xmm5, 1
        vpsrld  xmm7, xmm7, 24
        vpslld  xmm8, xmm6, 1
        vpsrld  xmm8, xmm8, 24
        vpand   xmm9, xmm5, [rip + CSignMask]
        vpand   xmm5, xmm5, [rip + CMantissa]
        vpand   xmm6, xmm6, [rip + CMantissa]
        vpor    xmm5, xmm5, [rip + CHidden]
        vpor    xmm6, xmm6, [rip + CHidden]
        vpslld  xmm5, xmm5, 3
        vpslld  xmm6, xmm6, 3
        vpsubd  xmm8, xmm7, xmm8
        vpsrlvd xmm6, xmm6, xmm8
        vpand   xmm6, xmm6, [rip + CNot3]
        vpaddd  xmm8, xmm5, xmm6
        vpsubd  xmm5, xmm5, xmm6
        vpand   xmm5, xmm5, xmm4
        vpandn  xmm4, xmm4, xmm8
        vpor    xmm5, xmm5, xmm4
        vpxor   xmm0, xmm0, xmm0
        vpcmpeqd xmm10, xmm5, xmm0
        vcvtdq2ps xmm6, xmm5
        vpsrld  xmm6, xmm6, 23
        vpsubd  xmm6, xmm6, [rip + C127]
        vmovdqu xmm8, [rip + COne]
        vpsllvd xmm8, xmm8, xmm6
        vpcmpgtd xmm8, xmm8, xmm5
        vpaddd  xmm6, xmm6, xmm8
        vpsubd  xmm6, xmm6, [rip + C26]
        vpaddd  xmm7, xmm7, xmm6
        vpsubd  xmm8, xmm0, xmm6
        vpsllvd xmm8, xmm5, xmm8
        vpsrlvd xmm5, xmm5, xmm6
        vpor    xmm5, xmm5, xmm8
        vpsrld  xmm5, xmm5, 3
        vpand   xmm5, xmm5, [rip + CMantissa]
        vpslld  xmm6, xmm7, 23
        vpor    xmm5, xmm5, xmm6
        vpcmpgtd xmm8, xmm7, [rip + C255]
        vmovdqu xmm6, [rip + COne]
        vpcmpgtd xmm6, xmm6, xmm7
        vpand   xmm0, xmm8, [rip + CAbsMask]
        vpandn  xmm5, xmm8, xmm5
        vpor    xmm5, xmm5, xmm0
        vpor    xmm0, xmm6, xmm10
        vpandn  xmm5, xmm0, xmm5
        vpandn  xmm0, xmm10, xmm9
        vpor    xmm5, xmm5, xmm0
        vpandn  xmm6, xmm10, xmm6
        vmovdqa xmm0, xmm2
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpxor   xmm4, xmm4, xmm4
        vpcmpeqd xmm2, xmm2, xmm4
        vpcmpeqd xmm3, xmm3, xmm4
        vpor    xmm4, xmm2, xmm3
        vpand   xmm9, xmm2, xmm3
        vpand   xmm9, xmm9, xmm0
        vpand   xmm9, xmm9, xmm1
        vpand   xmm9, xmm9, [rip + CSignMask]
        vpandn  xmm10, xmm3, xmm2
        vpand   xmm10, xmm10, xmm1
        vpandn  xmm2, xmm2, xmm3
        vpand   xmm2, xmm2, xmm0
        vpor    xmm9, xmm9, xmm10
        vpor    xmm9, xmm9, xmm2
        vpandn  xmm5, xmm4, xmm5
        vpor    xmm5, xmm5, xmm9
        vpandn  xmm6, xmm4, xmm6
        vpandn  xmm8, xmm4, xmm8
        vmovdqa xmm0, xmm5
        vpshufd xmm8, xmm8, $1B
        vpshufd xmm6, xmm6, $1B
        vmovmskps eax, xmm8
        vmovmskps edx, xmm6
        SHL     eax, 12
        SHL     edx, 8
        OR      eax, edx
        vzeroupper
end;

function HostAVX2: Boolean;
asm
        .       NOFRAME
        mov     r10, rbx                       // CPUID clobbers nonvolatile RBX
        XOR     eax, eax
        cpuid
        cmp     eax, 7
        jb      @@No
        mov     eax, 1
        cpuid
        AND     ecx, $1C000000                 // XSAVE, OSXSAVE, AVX
        cmp     ecx, $1C000000
        jne     @@No
        XOR     ecx, ecx
        xgetbv
        AND     eax, 6                         // OS saves XMM and YMM state
        cmp     eax, 6
        jne     @@No
        mov     eax, 7
        XOR     ecx, ecx
        cpuid
        SHR     ebx, 5                         // AVX2 in leaf 7, subleaf 0
        AND     ebx, 1
        mov     eax, ebx
        jmp     @@Done

@@No:
        XOR     eax, eax

@@Done:
        mov     rbx, r10
end;

// AVX-512 F, DQ and VL, with the OS saving the opmask and ZMM state.
function HostAVX512: Boolean;
asm
        .       NOFRAME
        mov     r10, rbx
        mov     eax, 1
        cpuid
        AND     ecx, $08000000                 // OSXSAVE
        jz      @@No
        XOR     ecx, ecx
        xgetbv
        AND     eax, $E6                       // XMM, YMM, opmask, ZMM_Hi256, Hi16_ZMM
        cmp     eax, $E6
        jne     @@No
        mov     eax, 7
        XOR     ecx, ecx
        cpuid
        AND     ebx, $80030000                 // AVX512F (16), DQ (17), VL (31)
        cmp     ebx, $80030000
        jne     @@No
        mov     eax, 1
        jmp     @@Done

@@No:
        XOR     eax, eax

@@Done:
        mov     rbx, r10
end;

// FMA3 (with AVX2 present).
function HostFMA: Boolean;
asm
        .       NOFRAME
        mov     r10, rbx
        mov     eax, 1
        cpuid
        SHR     ecx, 12
        AND     ecx, 1
        mov     eax, ecx
        mov     rbx, r10
end;

type
  TVectorProc = procedure(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);

var
  Mul4Proc, Add4Proc: TVectorProc;

procedure PS2Mul4(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
begin
  // (The four-field routines truncate: the multiplier's lost bit here, the
  // lanes found before R, which may be A or B, is written.)
  var Lost: Cardinal := 0;
  for var K := 0 to 3 do
    if PS2MulLosesBit(A.UW[K], B.UW[K]) then
      Lost := Lost or (Cardinal(1) shl K);
  Mul4Proc(A, B, R, Flags);
  if Lost <> 0 then
    for var K := 0 to 3 do
      if (Lost and (Cardinal(1) shl K)) <> 0 then
        Dec(R.UW[K]);
end;

procedure PS2Add4(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
asm
        .       NOFRAME
        jmp     qword ptr[rip + Add4Proc]
end;

{$ELSE}

procedure PS2Itof4(const A: TPS2Reg128; Shift: Integer; out R: TPS2Reg128);
begin
  var Scale: Double := 1;
  case Shift of
    4:
      Scale := 1 / 16;
    12:
      Scale := 1 / 4096;
    15:
      Scale := 1 / 32768;
  end;
  for var K := 0 to 3 do
  begin
    var V: Single := A.SW[K] * Scale;
    R.UW[K] := PCardinal(@V)^;
  end;
end;

procedure PS2Ftoi4(const A: TPS2Reg128; Shift: Integer; out R: TPS2Reg128);
begin
  var Scale: Double := 1;
  case Shift of
    4:
      Scale := 16;
    12:
      Scale := 4096;
    15:
      Scale := 32768;
  end;
  for var K := 0 to 3 do
  begin
    var V := EEFloatIn(A.UW[K]) * Scale;
    if V >= 2147483647.0 then
      R.UW[K] := $7FFFFFFF
    else if V <= -2147483648.0 then
      R.UW[K] := $80000000
    else
      R.SW[K] := Trunc(V);
  end;
end;

procedure PS2Mul4(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
begin
  Flags := 0;
  for var K := 0 to 3 do
  begin
    var F: Cardinal;
    R.UW[K] := PS2FloatMul(A.UW[K], B.UW[K], F);
    if (F and 1) <> 0 then
      Flags := Flags or (Cardinal(1) shl K);
    if (F and 2) <> 0 then
      Flags := Flags or (Cardinal(16) shl K);
  end;
end;

procedure PS2Add4(const A, B: TPS2Reg128; out R: TPS2Reg128; out Flags: Cardinal);
begin
  Flags := 0;
  for var K := 0 to 3 do
  begin
    var F: Cardinal;
    R.UW[K] := PS2FloatAdd(A.UW[K], B.UW[K], F);
    if (F and 1) <> 0 then
      Flags := Flags or (Cardinal(1) shl K);
    if (F and 2) <> 0 then
      Flags := Flags or (Cardinal(16) shl K);
  end;
end;

{$ENDIF}

function RegisterOU(Flags: Cardinal): NativeUInt;
begin
  Result := 0;
  for var K := 0 to 3 do
  begin
    if Flags and (Cardinal(1) shl K) <> 0 then
      Result := Result or (NativeUInt(1) shl (15 - K));
    if Flags and (Cardinal(16) shl K) <> 0 then
      Result := Result or (NativeUInt(1) shl (11 - K));
  end;
end;

function ModelItofRegisters(const A, B: TPS2Reg128; Context: Pointer; out R: TPS2Reg128): NativeUInt;
begin
  PS2Itof4(A, Integer(PCardinal(Context)^ shr 23), R);
  Result := 0;
end;

function ModelFtoiRegisters(const A, B: TPS2Reg128; Context: Pointer; out R: TPS2Reg128): NativeUInt;
begin
  PS2Ftoi4(A, Integer(PCardinal(Context)^ shr 23), R);
  Result := 0;
end;

function PS2RegisterFixed(Special: Cardinal; out Native, Model, Parameters: Pointer): Boolean;
begin
  Result := False;
  Native := nil;
  Model := nil;
  Parameters := nil;
{$IFDEF PS2_VU_SSE}
  if not VectorAVX2 or (Special < $10) or (Special > $17) then
    Exit;
  Parameters := @FixedVectorScale[Special and 3];
  if Special < $14 then
  begin
    Native := @FixedToSingle;
    Model := @ModelItofRegisters;
  end
  else
  begin
    Native := @SingleToFixed;
    Model := @ModelFtoiRegisters;
  end;
  Result := True;
{$ENDIF}
end;

function ModelAddRegisters(const A, B: TPS2Reg128; Context: Pointer; out R: TPS2Reg128): NativeUInt;
begin
  var Flags: Cardinal;
  PS2Add4(A, B, R, Flags);
  Result := RegisterOU(Flags);
end;

function ModelMulRegisters(const A, B: TPS2Reg128; Context: Pointer; out R: TPS2Reg128): NativeUInt;
begin
  var Flags: Cardinal;
  PS2Mul4(A, B, R, Flags);
  Result := RegisterOU(Flags);
end;

function ModelMinRegisters(const A, B: TPS2Reg128; Context: Pointer; out R: TPS2Reg128): NativeUInt;
begin
  for var K := 0 to 3 do
    if PS2FloatKey(A.UW[K]) <= PS2FloatKey(B.UW[K]) then
      R.UW[K] := A.UW[K]
    else
      R.UW[K] := B.UW[K];
  Result := 0;
end;

function ModelMaxRegisters(const A, B: TPS2Reg128; Context: Pointer; out R: TPS2Reg128): NativeUInt;
begin
  for var K := 0 to 3 do
    if PS2FloatKey(A.UW[K]) >= PS2FloatKey(B.UW[K]) then
      R.UW[K] := A.UW[K]
    else
      R.UW[K] := B.UW[K];
  Result := 0;
end;

function ModelMaddRegisters(const A, B: TPS2Reg128; Context: Pointer; out R: TPS2Reg128): NativeUInt;
begin
  var Product: TPS2Reg128;
  var MulFlags, AddFlags: Cardinal;
  PS2Mul4(A, B, Product, MulFlags);
  PS2Add4(PPS2Reg128(Context)^, Product, R, AddFlags);
  Result := RegisterOU(MulFlags or AddFlags);
end;

function ModelMsubRegisters(const A, B: TPS2Reg128; Context: Pointer; out R: TPS2Reg128): NativeUInt;
begin
  var Product: TPS2Reg128;
  var MulFlags, AddFlags: Cardinal;
  PS2Mul4(A, B, Product, MulFlags);
  for var K := 0 to 3 do
    Product.UW[K] := Product.UW[K] xor $80000000;
  PS2Add4(PPS2Reg128(Context)^, Product, R, AddFlags);
  Result := RegisterOU(MulFlags or AddFlags);
end;

function PS2RegisterAccNative(Subtract: Boolean; Mode: TRoundingMode): Pointer;
begin
  Result := nil;
{$IFDEF PS2_VU_SSE}
  if VectorAVX2 then
    if VectorAVX512 and (Mode = rmNearest) then
    begin
      if Subtract then
        Result := @MsubRegistersRN512
      else
        Result := @MaddRegistersRN512;
    end
    else if (Mode = rmNearest) and VectorFMA then
    begin
      if Subtract then
        Result := @MsubRegistersRN
      else
        Result := @MaddRegistersRN;
    end
    else if Mode = rmTruncate then
    begin
      if Subtract then
        Result := @MsubRegistersRZ
      else
        Result := @MaddRegistersRZ;
    end
    else if Subtract then
      Result := @RegisterMsubExact
    else
      Result := @RegisterMaddExact;
{$ENDIF}
end;

function PS2PollMaddNative(Mode: TRoundingMode): Pointer;
begin
  Result := nil;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 then
    if Mode = rmTruncate then
      Result := @PollMaddRZ
    else
      Result := @PollMaddSeparate;
{$ENDIF}
end;

function PS2RegisterAccCachedNative(Subtract: Boolean; Mode: TRoundingMode): Pointer;
begin
  Result := nil;
{$IFDEF PS2_VU_SSE}
  if VectorAVX2 then
    if VectorAVX512 and (Mode = rmNearest) then
    begin
      if Subtract then
        Result := @MsubRegistersCachedRN512
      else
        Result := @MaddRegistersCachedRN512;
    end
    else if Subtract then
      Result := @RegisterMsubExactCached
    else
      Result := @RegisterMaddExactCached;
{$ENDIF}
end;

function PS2SelectMaddRange(VF: PPS2Reg128; Registers: Cardinal; Original: Pointer): Pointer;
begin
  Result := Original;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 and (Original = @MaddRegistersRN512) and MaddRangeInputs(VF, Registers) then
    Result := @MaddRegistersRangeRN512;
{$ENDIF}
end;

// Called directly by scheduled code with live kept vectors. Both this
// gate and MaddRangeValidMask use only the low vector scratch registers.
function PS2MaddRangeValidMask(VF: PPS2Reg128; Registers: Cardinal; Original: Pointer): Cardinal;
{$IFDEF PS2_VU_SSE}
asm
        .       NOFRAME
        cmp     byte ptr[rip + VectorAVX512], 0
        je      @@No
        lea     rax, [rip + MaddRegistersRN512]
        cmp     r8, rax
        je      MaddRangeValidMask
@@No:
        xor     eax, eax
end;
{$ELSE}
begin
  Result := 0;
end;
{$ENDIF}

function PS2MaddRangeNative: Pointer;
begin
  Result := nil;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 then
    Result := @MaddRegistersRangeRN512;
{$ENDIF}
end;

function PS2MaddRangeCachedNative: Pointer;
begin
  Result := nil;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 then
    Result := @MaddRegistersRangeCachedRN512;
{$ENDIF}
end;

function PS2MaddRangeRun(VF, ACC: PPS2Reg128; First, Rest: UInt64): NativeUInt;
begin
  Result := $FFFFFFFF;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 then
    Result := MaddRangeRun(VF, ACC, First, Rest);
{$ENDIF}
end;

function PS2MaddRegionRun(VF, ACC: PPS2Reg128; Plan: PPS2VUMaddRegion; Scratch: PPS2Reg128): NativeUInt;
begin
  Result := $FFFFFFFF;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 then
    Result := MaddRegionRun(VF, ACC, Plan, Scratch);
{$ENDIF}
end;

type
  TPS2VUMaddSources = array[0..3] of Cardinal;

procedure FillParallelWeights(var Term: TPS2VUParallelMaddTerm; const Sources: TPS2VUMaddSources);
begin
  Term.SourceB := Sources[0] and not Cardinal(15);
  var Common := True;
  for var G := 1 to 3 do
    Common := Common and ((Sources[G] and not Cardinal(15)) = Term.SourceB);
  if not Common then
    Term.SourceB := $FFFFFFFF;
  for var G := 0 to 3 do
  begin
    var SourceB := Sources[G];
    if Common then
    begin
      var Lane := (SourceB and 15) shr 2;
      for var L := 0 to 3 do
        Term.Lanes[G * 4 + L] := Lane;
    end
    else
      Term.Lanes[G] := SourceB;
  end;
end;

function PS2PlanParallelMadd(const Mixed: TPS2VUMaddRegion; out Plan: TPS2VUParallelMaddRegion; AllowPartial: Boolean): Boolean;
begin
  Result := False;
  Plan := Default(TPS2VUParallelMaddRegion);
  if (Mixed.Count < 8) or (Mixed.Count > Length(Mixed.Terms)) or (Mixed.Terms[0].Operation <> 0) then
    Exit;
  // Every chain starts with MULA, adds to its own ACC, then writes exactly
  // one VF result. The caller has proved that no term reads a written VF.
  var Count := 1;
  while (Count < Mixed.Count) and (Mixed.Terms[Count].Operation = 1) do
    Inc(Count);
  if (Count < 2) or (Count >= Mixed.Count) or (Mixed.Terms[Count].Operation <> 2) then
    Exit;
  Inc(Count);
  if Count > Length(Plan.Terms) then
    Exit;
  var Groups := 1;
  while (Groups < 4) and ((Groups + 1) * Count <= Mixed.Count) do
  begin
    var Matches := True;
    for var K := 0 to Count - 1 do
    begin
      var A := Mixed.Terms[K];
      var B := Mixed.Terms[Groups * Count + K];
      if (A.Operation <> B.Operation) or (A.SourceA <> B.SourceA) then
      begin
        Matches := False;
        Break;
      end;
    end;
    if not Matches then
      Break;
    Inc(Groups);
  end;
  if Groups < 2 then
    Exit;
  var FullGroups := Groups;
  if AllowPartial and (Groups < 4) then
  begin
    var Partial := 0;
    while (Partial < Count - 1) and (Groups * Count + Partial < Mixed.Count) do
    begin
      var A := Mixed.Terms[Partial];
      var B := Mixed.Terms[Groups * Count + Partial];
      if (A.Operation <> B.Operation) or (A.SourceA <> B.SourceA) then
        Break;
      Inc(Partial);
    end;
    if Partial >= 2 then
    begin
      Plan.PartialCount := Partial;
      Plan.CaptureAt := Count - Partial + 1;
      Inc(Groups);
    end;
  end;
  Plan.Count := Count;
  Plan.Groups := Groups;
  Plan.FirstRemaining := Count;
  for var G := 0 to FullGroups - 1 do
    Plan.Destinations[G] := Mixed.Terms[(G + 1) * Count - 1].Destination;
  for var K := 0 to Count - 1 do
  begin
    Plan.Terms[K].SourceA := Mixed.Terms[K].SourceA;
    // After the incomplete chain has been captured, duplicate chain zero
    // into its now unused lanes, just as for the ordinary unused groups.
    var Sources: TPS2VUMaddSources;
    for var G := 0 to 3 do
    begin
      var Group := G;
      if (Group >= Groups) or ((Plan.PartialCount <> 0) and (Group = FullGroups) and (K >= Plan.PartialCount)) then
        Group := 0;
      Sources[G] := Mixed.Terms[Group * Count + K].SourceB;
    end;
    FillParallelWeights(Plan.Terms[K], Sources);
  end;
  // The direct staged route has four independent terms and no ragged
  // successor. Every term shares a weight vector across its groups.
  if (Count = 4) and (Plan.PartialCount = 0) and (Plan.Terms[0].SourceB = 0) then
  begin
    Plan.DirectStage := True;
    for var Lane in Plan.Terms[0].Lanes do
      Plan.DirectStage := Plan.DirectStage and (Lane = 3);
    for var K := 1 to 3 do
      Plan.DirectStage := Plan.DirectStage and (Plan.Terms[K].SourceB <> $FFFFFFFF);
    if Plan.DirectStage then
      for var K := 0 to 3 do
        Plan.DirectInputs := Plan.DirectInputs or (Cardinal(1) shl (Plan.Terms[K].SourceA div 16))
          or (Cardinal(1) shl (Plan.Terms[K].SourceB div 16));
  end;
  Result := True;
end;

// Independent MADD results do not modify their common ACC. One SIMD
// multiply/add step can therefore produce up to four original VF writes,
// optionally sharing the preceding original MULA as their seed.
function PS2PlanParallelOutputs(const Mixed: TPS2VUMaddRegion; out Plan: TPS2VUParallelMaddRegion): Boolean;
var
  Sources: TPS2VUMaddSources;
begin
  Plan := Default(TPS2VUParallelMaddRegion);
  Result := False;
  if Mixed.Count < 3 then
    Exit;
  var Seed := Ord(Mixed.Terms[0].Operation = 0);
  if Mixed.Count - Seed < 3 then
    Exit;
  var SourceA := Mixed.Terms[Seed].SourceA;
  var Groups := 0;
  for var G := 0 to Min(Mixed.Count - Seed, 4) - 1 do
  begin
    var Term := Mixed.Terms[Seed + G];
    if (Term.Operation <> 2) or (Term.SourceA <> SourceA) then
      Break;
    Sources[G] := Term.SourceB;
    Plan.Destinations[G] := Term.Destination;
    Inc(Groups);
  end;
  if Groups < 3 then
    Exit;
  for var G := Groups to 3 do
    Sources[G] := Sources[0];
  Plan.Count := Seed + 1;
  Plan.Groups := Groups;
  Plan.Terms[Seed].SourceA := SourceA;
  FillParallelWeights(Plan.Terms[Seed], Sources);
  if Seed <> 0 then
  begin
    Plan.FirstRemaining := Plan.Count;
    Plan.Terms[0].SourceA := Mixed.Terms[0].SourceA;
    for var G := 0 to 3 do
      Sources[G] := Mixed.Terms[0].SourceB;
    FillParallelWeights(Plan.Terms[0], Sources);
  end;
  Result := True;
end;

function PS2PlanParallelMul(const Words: array of Cardinal; out Plan: TPS2VUParallelMulRegion): Boolean;
var
  Masks: array[0..3] of Cardinal;
begin
  Plan := Default(TPS2VUParallelMulRegion);
  Result := False;
  var Available := 0;
  var Written: Cardinal := 0;
  for var K := 0 to Length(Words) div 2 - 1 do
  begin
    var U := Words[K * 2 + 1];
    if (Words[K * 2] <> $8000033C) or (U shr 25 <> 0) or (((U shr 21) and 15) <> 15) then
      Break;
    var Kind: Integer;
    case U and $3F of
      $2A: Kind := 0;
      $18..$1B: Kind := 1;
      $1E: Kind := 2;
    else
      Break;
    end;
    if Available = 0 then
      Plan.Kind := Kind
    else if Kind <> Plan.Kind then
      Break;
    var A := (U shr 11) and 31;
    var B := (U shr 16) and 31;
    var D := (U shr 6) and 31;
    var Inputs := Cardinal(1) shl A;
    if Kind <> 2 then
      Inputs := Inputs or (Cardinal(1) shl B);
    if (Inputs and Written) <> 0 then
      Break;
    if D <> 0 then
      Written := Written or (Cardinal(1) shl D);
    if Available < 4 then
    begin
      Plan.SourceA[Available] := A * 16;
      if Kind <> 2 then
      begin
        Plan.SourceB[Available] := B * 16;
        if Kind = 1 then
          Inc(Plan.SourceB[Available], (U and 3) * 4);
      end;
      Plan.Destinations[Available] := D * 16;
      Masks[Available] := Inputs;
    end;
    Inc(Available);
  end;
  if Available < 3 then
    Exit;
  Plan.Count := Min(4, Available);
  // A longer span of six products is better split as two triples.
  if (Available > 4) and (Available mod 4 = 2) then
    Plan.Count := 3;
  for var G := 0 to Plan.Count - 1 do
    Plan.Inputs := Plan.Inputs or Masks[G];
  for var G := Plan.Count to 3 do
  begin
    Plan.SourceA[G] := Plan.SourceA[0];
    Plan.SourceB[G] := Plan.SourceB[0];
    Plan.Destinations[G] := 0;
  end;
  Result := True;
end;

function PS2MulParallelRegionRun(VF: PPS2Reg128; I: Cardinal; Plan: PPS2VUParallelMulRegion): NativeUInt;
begin
  Result := $FFFFFFFF;
{$IFDEF PS2_VU_SSE}
  if not VectorAVX512 or not MaddRangeInputs(VF, Plan.Inputs) then
    Exit;
  if Plan.Kind = 2 then
  begin
    var Magnitude := I and $7FFFFFFF;
    if (Magnitude <> 0) and ((Magnitude < MaddRangeMin[0]) or (Magnitude > MaddRangeMin[0] + MaddRangeWidth[0])) then
      Exit;
  end;
  Result := MulParallelRegionRun(VF, I, Plan);
{$ENDIF}
end;

function PS2PlanLoadedMadd(const Words: array of Cardinal; out Plan: TPS2VULoadedMaddRegion): Boolean;

begin
  Result := False;
  Plan := Default(TPS2VULoadedMaddRegion);
  var Mixed := Default(TPS2VUMaddRegion);
  var ReadMask: Cardinal := 0;
  var Written: Cardinal := 0;
  var Loaded: Cardinal := 0;
  for var I := 0 to Min(Length(Words) div 2, Length(Mixed.Terms)) - 1 do
  begin
    var Lower := Words[I * 2];
    var Upper := Words[I * 2 + 1];
    if (Upper shr 25 <> 0) or (((Upper shr 21) and 15) <> 15) then
      Break;
    var Fn := Upper and $3F;
    var Acc := Fn >= $3C;
    if Acc then
      Fn := ((Upper shr 4) and $7C) or (Upper and 3);
    var Operation: Cardinal;
    if Acc and (Fn in [$18..$1B]) then
      Operation := 0
    else if Fn in [$08..$0B] then
    begin
      if Acc then
        Operation := 1
      else
        Operation := 2;
    end
    else
      Break;
    var A := (Upper shr 11) and 31;
    var B := (Upper shr 16) and 31;
    var Dest := (Upper shr 6) and 31;
    var Sources := (Cardinal(1) shl A) or (Cardinal(1) shl B);
    if (Sources and Written) <> 0 then
      Break;
    var LoadReg := 0;
    if Lower <> $8000033C then
    begin
      if (Lower shr 25 <> 0) or (((Lower shr 21) and 15) <> 15) then
        Break;
      LoadReg := (Lower shr 16) and 31;
      var Bit := Cardinal(1) shl LoadReg;
      // Upper reads the old VF. A load can be hoisted only before every
      // use of its new value, and cannot replace an earlier result.
      if (LoadReg = 0) or ((Bit and (ReadMask or Sources or Written or Loaded)) <> 0) then
        Break;
      if (Operation = 2) and (Dest = Cardinal(LoadReg)) then
        Break;
    end;
    if (Operation = 2) and (Dest <> 0) and (((Loaded or Written) and (Cardinal(1) shl Dest)) <> 0) then
      Break;
    ReadMask := ReadMask or Sources;
    if LoadReg <> 0 then
    begin
      Loaded := Loaded or (Cardinal(1) shl LoadReg);
      var L := Plan.LoadCount;
      Plan.Loads[L].PairIndex := I;
      Plan.Loads[L].Reg := LoadReg;
      Plan.Loads[L].Base := (Lower shr 11) and 15;
      var Offset := Integer(Lower and $7FF);
      if (Offset and $400) <> 0 then
        Dec(Offset, $800);
      Plan.Loads[L].Offset := Offset;
      Inc(Plan.LoadCount);
      Plan.Commits[Plan.CommitCount].PairIndex := I;
      Plan.Commits[Plan.CommitCount].Reg := LoadReg;
      Inc(Plan.CommitCount);
    end;
    if (Operation = 2) and (Dest <> 0) then
    begin
      // A destination may not feed the region; independent chains write
      // their final values only.
      Written := Written or (Cardinal(1) shl Dest);
      Plan.Commits[Plan.CommitCount].PairIndex := I;
      Plan.Commits[Plan.CommitCount].Reg := Dest;
      Inc(Plan.CommitCount);
    end;
    Mixed.Terms[I].SourceA := A * 16;
    Mixed.Terms[I].SourceB := B * 16 + (Upper and 3) * 4;
    Mixed.Terms[I].Destination := Dest * 16;
    Mixed.Terms[I].Operation := Operation;
    Inc(Mixed.Count);
  end;
  if not PS2PlanParallelMadd(Mixed, Plan.Parallel) then
    Exit;
  Plan.PairCount := Plan.Parallel.Count * Plan.Parallel.Groups;
  if Plan.PairCount < 8 then
    Exit;
  while (Plan.LoadCount > 0) and (Plan.Loads[Plan.LoadCount - 1].PairIndex >= Plan.PairCount) do
    Dec(Plan.LoadCount);
  if Plan.LoadCount = 0 then
    Exit;
  while (Plan.CommitCount > 0) and (Plan.Commits[Plan.CommitCount - 1].PairIndex >= Plan.PairCount) do
    Dec(Plan.CommitCount);
  for var I := 0 to Plan.PairCount - 1 do
  begin
    var T := Mixed.Terms[I];
    Plan.Inputs := Plan.Inputs or (Cardinal(1) shl (T.SourceA shr 4)) or (Cardinal(1) shl (T.SourceB shr 4));
  end;
  Result := True;
end;

function PS2MaddParallelRegionRun(VF, ACC: PPS2Reg128; Plan: PPS2VUParallelMaddRegion): NativeUInt;
begin
  Result := $FFFFFFFF;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 and (Plan <> nil) and not Plan.VectorPair then
    Result := MaddParallelRegionRun(VF, ACC, Plan, 0);
{$ENDIF}
end;

function PS2MaddParallelStageRun(VF: PPS2Reg128; Plan: PPS2VUParallelMaddRegion; var Stage: TPS2VUParallelMaddStage): NativeUInt;
begin
  Result := $FFFFFFFF;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 and (Plan <> nil) and (Plan.FirstRemaining = Plan.Count)
    and (Plan.PartialCount = 0) and (Plan.CaptureAt = 0) and (Plan.Groups in [2..4]) then
  begin
    if Plan.DirectStage or Plan.VectorPair then
      Result := MaddStageDirectRun(VF, @Stage.Results[0], Plan, Plan.VectorPair);
    if (Result = $FFFFFFFF) and not Plan.VectorPair then
      Result := MaddParallelRegionRun(VF, @Stage.Results[0], Plan, 1);
    if Result <> $FFFFFFFF then
      for var G := 0 to Plan.Groups - 1 do
        Stage.MAC[G] := ((Stage.ZeroMask shr (G * 4)) and 15) or (((Stage.SignMask shr (G * 4)) and 15) shl 4);
  end;
{$ENDIF}
end;

function PS2MaddParallelStageRun(VF: PPS2Reg128; Plan: PPS2VUParallelMaddRegion; var Stage: TPS2VUParallelMaddStage; Inputs: Cardinal; Original: Pointer): NativeUInt;
begin
  Result := $FFFFFFFF;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 and (Original = @MaddRegistersRN512) and (Plan <> nil) and (Plan.FirstRemaining = Plan.Count)
    and (Plan.PartialCount = 0) and (Plan.CaptureAt = 0) and (Plan.Groups in [2..4]) then
  begin
    if (Plan.DirectStage or Plan.VectorPair) and (Plan.DirectInputs = Inputs) then
      Result := MaddStageDirectRun(VF, @Stage.Results[0], Plan, True);
    if (Result = $FFFFFFFF) and not Plan.VectorPair then
    begin
      if not MaddRangeInputs(VF, Inputs) then
        Exit;
      Result := MaddParallelRegionRun(VF, @Stage.Results[0], Plan, 1);
    end;
    if Result <> $FFFFFFFF then
      for var G := 0 to Plan.Groups - 1 do
        Stage.MAC[G] := ((Stage.ZeroMask shr (G * 4)) and 15) or (((Stage.SignMask shr (G * 4)) and 15) shl 4);
  end;
{$ENDIF}
end;

{$IF DEFINED(MSWINDOWS) AND DEFINED(CPUX64)}
type
  TWideOp = (woAnd, woSub, woXor, woAdd, woOr, woAndNot, woMax, woMin,
    woShiftLeftVariable, woLogic, woTest, woTestNot, woBlend, woMulFloat,
    woAddFloat, woCompareUnsigned, woCompareSigned, woMove, woAbs,
    woMaskToVector, woVectorToMask, woShuffle, woIntToFloat, woFloatToInt);

  TWideCode = packed record
    Map, Prefix, Opcode: Byte;
  end;

const
  WideCodes: array[TWideOp] of TWideCode = (
    (Map:1; Prefix:1; Opcode:$DB), (Map:1; Prefix:1; Opcode:$FA),
    (Map:1; Prefix:1; Opcode:$EF), (Map:1; Prefix:1; Opcode:$FE),
    (Map:1; Prefix:1; Opcode:$EB), (Map:1; Prefix:1; Opcode:$DF),
    (Map:2; Prefix:1; Opcode:$3D), (Map:2; Prefix:1; Opcode:$39),
    (Map:2; Prefix:1; Opcode:$47), (Map:3; Prefix:1; Opcode:$25),
    (Map:2; Prefix:1; Opcode:$27), (Map:2; Prefix:2; Opcode:$27),
    (Map:2; Prefix:1; Opcode:$65), (Map:1; Prefix:0; Opcode:$59),
    (Map:1; Prefix:0; Opcode:$58), (Map:3; Prefix:1; Opcode:$1E),
    (Map:3; Prefix:1; Opcode:$1F), (Map:1; Prefix:1; Opcode:$6F),
    (Map:2; Prefix:1; Opcode:$1E), (Map:2; Prefix:2; Opcode:$38),
    (Map:2; Prefix:2; Opcode:$39), (Map:1; Prefix:1; Opcode:$70),
    (Map:1; Prefix:0; Opcode:$5B), (Map:1; Prefix:2; Opcode:$5B));

  WideShiftCode: TWideCode = (Map:1; Prefix:1; Opcode:$72);
  WideLoadCode: TWideCode = (Map:1; Prefix:2; Opcode:$6F);
  WideStoreCode: TWideCode = (Map:1; Prefix:2; Opcode:$7F);
  WideBroadcastCode: TWideCode = (Map:2; Prefix:1; Opcode:$58);
  WideBroadcastQuadCode: TWideCode = (Map:2; Prefix:1; Opcode:$5A);
  WideInsertQuadCode: TWideCode = (Map:3; Prefix:1; Opcode:$38);

  // Volatile ZMM registers: private ACC, arithmetic constants and raw masks.
  ZExp = 17; ZMulMin = 18; ZMulSpan = 19; ZAddMax = 20;
  ZSign = 21; ZGuard = 22; ZAbs = 23; ZZero = 24;
  ZACC = 25; ZMantissa = 26; ZOdd = 27; ZFixedLast = 28;
  ZOneFloat = 29; ZAddSpan = 30; ZAddMin = 31;
  PlainMulMin = 13; PlainMulSpan = 14; ProductMin = 15;

// EVEX encodes the two register extensions and vvvv inverted. A memory
// operand here has a fixed base and a full displacement, never a SIB index.
procedure WideEVEX(J: TJitAsm; const Code: TWideCode; Reg, Src, RM: Integer;
  Mode, Mask: Byte; Zero, Round: Boolean; Disp, Immediate: Integer; Broadcast: Boolean = False);
begin
  var X: Byte := $40;
  if Mode = $C0 then
    X := Byte((not RM and 16) shl 2);
  var P0 := Byte(((not Reg and 8) shl 4) or X or ((not RM and 8) shl 2) or (not Reg and 16) or Code.Map);
  var P1 := Byte(((not Src and 15) shl 3) or 4 or Code.Prefix);
  var P2 := Byte($40 or ((not Src and 16) shr 1) or Mask);
  if Zero then
    P2 := P2 or $80;
  if Round then
    P2 := P2 or $30; // round toward zero, suppress all host exceptions
  if Broadcast then
    P2 := P2 or $10;
  J.EmitX64Bytes([$62, P0, P1, P2, Code.Opcode, Byte(Mode or ((Reg and 7) shl 3) or (RM and 7))]);
  if Mode <> $C0 then
    J.EmitX64DWord(Cardinal(Disp));
  if Immediate >= 0 then
    J.EmitX64Bytes([Byte(Immediate)]);
end;

// Select the most reused scratch slots. ACC already has its own ZMM.
// One initial read and one final write are enough for a retained slot.
function PlanWideRegisters(Terms: PPS2VUWideLoopTerm; Count: Integer;
  const KeepScores: array of Integer): TArray<Integer>;
const
  BroadcastRegs: array[0..3] of Integer = (ZFixedLast, ZOneFloat, ZAddSpan, ZAddMin);
var
  HasMul, HasMadd, HasAdd, HasFixed, HasItof, NeedsSign: Boolean;
  Used: Integer;
  Costs: array[0..3] of Integer;

  procedure Add(Reg: Integer);
  begin
    if Used < Length(Result) then
    begin
      Result[Used] := Reg;
      Inc(Used);
    end;
  end;

begin
  FillChar(Costs, SizeOf(Costs), 0);
  HasMul := False;
  HasMadd := False;
  HasAdd := False;
  HasFixed := False;
  HasItof := False;
  NeedsSign := False;
  for var I := 0 to Count - 1 do
  begin
    var T: PPS2VUWideLoopTerm := PPS2VUWideLoopTerm(PByte(Terms) + I * SizeOf(TPS2VUWideLoopTerm));
    var Kind := T.Operation and 7;
    HasMul := HasMul or (Kind in [0, 1]);
    HasMadd := HasMadd or (Kind = 1);
    HasAdd := HasAdd or (Kind = 7);
    HasFixed := HasFixed or (Kind = 4);
    HasItof := HasItof or (Kind = 6);
    Inc(Costs[0], Ord(Kind = 4));
    Inc(Costs[1], Ord(Kind = 6));
    Inc(Costs[2], 2 * Ord(Kind = 7));
    Inc(Costs[3], 2 * Ord(Kind = 7));
    NeedsSign := NeedsSign or (Kind = 7) or ((Kind = 1) and ((T.Operation and 8) <> 0));
  end;
  SetLength(Result, Length(KeepScores));
  Used := 0;
  // XMM5 and the high ZMM registers are volatile on Win64. Constants
  // not used by this immutable graph are available for retained values.
  Add(5);
  Add(16);
  if not HasAdd then
  begin
    Add(ZAddSpan);
    Add(ZAddMin);
  end;
  if not HasFixed then
    Add(ZFixedLast);
  if not HasItof then
    Add(ZOneFloat);
  if not NeedsSign then
    Add(ZSign);
  if not HasMadd then
    Add(ZAddMax);
  if not HasMadd and not HasAdd then
  begin
    Add(ZGuard);
    if not HasFixed then
      Add(ZZero);
  end;
  if not HasMul then
  begin
    Add(ZMulMin);
    Add(ZMulSpan);
    Add(ZMantissa);
    Add(ZOdd);
  end;
  // A rare constant can be folded into its EVEX memory operand. Buy
  // another retained slot only when its reuse score exceeds that cost.
  while Used < Length(Result) do
  begin
    var Best := -1;
    for var K := 0 to High(Costs) do
      if (Costs[K] > 0) and ((Best < 0) or (Costs[K] < Costs[Best])) then
        Best := K;
    if (Best < 0) or (Costs[Best] >= KeepScores[Used]) then
      Break;
    Add(BroadcastRegs[Best]);
    Costs[Best] := 0;
  end;
  SetLength(Result, Used);
end;

function PlanWideKeep(Terms: PPS2VUWideLoopTerm; Count, Limit: Integer; out KeepScores: TArray<Integer>): TArray<Integer>;
var
  Reads, Writes, Scores: array[0..72] of Integer;
begin
  FillChar(Reads, SizeOf(Reads), 0);
  FillChar(Writes, SizeOf(Writes), 0);
  for var I := 0 to Count - 1 do
  begin
    var T: PPS2VUWideLoopTerm := PPS2VUWideLoopTerm(PByte(Terms) + I * SizeOf(TPS2VUWideLoopTerm));
    Inc(Reads[T.SourceA div 64]);
    if not ((T.Operation and 7) in [4, 5, 6]) then
      Inc(Reads[T.SourceB div 64]);
    if T.Destination <> $FFFFFFFF then
      Inc(Writes[T.Destination div 64]);
  end;
  for var R := 0 to High(Scores) do
    Scores[R] := Reads[R] + Writes[R] - Ord(Reads[R] <> 0) - Ord(Writes[R] <> 0);
  Scores[32] := 0;
  SetLength(Result, Limit);
  SetLength(KeepScores, Limit);
  var Used := 0;
  while Used < Length(Result) do
  begin
    var Best := -1;
    for var R := 0 to High(Scores) do
      if (Scores[R] > 0) and ((Best < 0) or (Scores[R] > Scores[Best])) then
        Best := R;
    if Best < 0 then
      Break;
    Result[Used] := Best;
    KeepScores[Used] := Scores[Best];
    Scores[Best] := 0;
    Inc(Used);
  end;
  SetLength(Result, Used);
  SetLength(KeepScores, Used);
end;

function CompileWideBody(J: TJitAsm; Terms: PPS2VUWideLoopTerm; Count: Integer;
  const Constants: array of NativeInt; const Keep, Registers: array of Integer; Compact: Boolean; FinalTerms: PPS2VUWideFinalTerms;
  GatherInputs: PPS2VUWideGatherInput; GatherCount: Integer; Live: PPS2VUWideLiveSlots): PByte;
var
  Failure: TJitLabel;
  KeepRegs: array[0..72] of Integer;
  KeepBits: array[0..72] of Cardinal;
  Known: array[0..72] of Boolean;
  Failures: array[0..2047] of TJitLabel;
  Dirty: Cardinal;
  ActiveMask: Cardinal;
  NextUse: array[0..144, 0..72] of SmallInt;
  RegisterSlots: array[0..10] of Integer;
  DirtySlots: array[0..72] of Boolean;
  Protected, GatherSlots: TPS2VUWideLiveSlots;
  CurrentTerm, NeverUse: Integer;
  CheckProduct: Boolean;

  procedure Vector(Op: TWideOp; Dst, A, B: Integer; Mask: Byte = 0;
    Zero: Boolean = False; Round: Boolean = False; Immediate: Integer = -1);
  begin
    WideEVEX(J, WideCodes[Op], Dst, A, B, $C0, Mask, Zero, Round, 0, Immediate);
  end;

  procedure VectorConstant(Op: TWideOp; Dst, A, Reg: Integer; Immediate: Integer = -1);
  begin
    for var R in Registers do
      if R = Reg then
      begin
        var Disp := Integer(Constants[Reg - ZExp - 2] - (J.Offset + 10 + Ord(Immediate >= 0)));
        WideEVEX(J, WideCodes[Op], Dst, A, 5, 0, 0, False, False, Disp, Immediate, True);
        Exit;
      end;
    Vector(Op, Dst, A, Reg, 0, False, False, Immediate);
  end;

  procedure Shift(Extension, Dst, Src, Bits: Integer);
  begin
    WideEVEX(J, WideShiftCode, Extension, Dst, Src, $C0, 0, False, False, 0, Bits);
  end;

  procedure LoadRaw(Reg, Offset: Integer);
  begin
    WideEVEX(J, WideLoadCode, Reg, 0, 3, $80, 0, False, False, Offset, -1); // RBX = VF
  end;

  procedure StoreRaw(Reg, Offset: Integer; Mask: Byte = 0);
  begin
    WideEVEX(J, WideStoreCode, Reg, 0, 3, $80, Mask, False, False, Offset, -1);
  end;

  procedure PlanNextUse;
  begin
    NeverUse := Count + 1;
    for var R := 0 to High(KeepRegs) do
      if R in Live^ then
        NextUse[Count, R] := Count
      else
        NextUse[Count, R] := NeverUse;
    for var I := Count - 1 downto 0 do
    begin
      NextUse[I] := NextUse[I + 1];
      var T: PPS2VUWideLoopTerm := PPS2VUWideLoopTerm(PByte(Terms) + I * SizeOf(TPS2VUWideLoopTerm));
      if (T.Destination <> $FFFFFFFF) and (T.Destination <> 32 * 64) then
        if T.Mask = $FFFF then
          NextUse[I, T.Destination div 64] := NeverUse
        else
          NextUse[I, T.Destination div 64] := I;
      NextUse[I, T.SourceA div 64] := I;
      if not ((T.Operation and 7) in [4, 5, 6]) then
        NextUse[I, T.SourceB div 64] := I;
    end;
  end;

  procedure ReleaseSlot(Slot: Integer);
  begin
    if KeepRegs[Slot] < 0 then
      Exit;
    for var K := 0 to High(Registers) do
      if RegisterSlots[K] = Slot then
      begin
        RegisterSlots[K] := -1;
        Break;
      end;
    KeepRegs[Slot] := -1;
    DirtySlots[Slot] := False;
  end;

  function ReserveSlot(Slot, Priority, At: Integer; const InUse: TPS2VUWideLiveSlots): Integer;
  begin
    Result := -1;
    var Best := -1;
    var Victim := -1;
    for var K := 0 to High(Registers) do
    begin
      var R := RegisterSlots[K];
      if R < 0 then
      begin
        Best := K;
        Victim := -1;
        Break;
      end;
      if R in InUse then
        Continue;
      if (Victim < 0) or (NextUse[At, R] > NextUse[At, Victim]) or
        ((NextUse[At, R] = NextUse[At, Victim]) and
         ((not DirtySlots[R] and DirtySlots[Victim]) or ((DirtySlots[R] = DirtySlots[Victim]) and (R < Victim)))) then
      begin
        Victim := R;
        Best := K;
      end;
    end;
    if Best < 0 then
      Exit;
    if Victim >= 0 then
    begin
      if NextUse[At, Victim] <= Priority then
        Exit;
      if DirtySlots[Victim] and (NextUse[At, Victim] <> NeverUse) then
        StoreRaw(Registers[Best], Victim * 64);
      KeepRegs[Victim] := -1;
      DirtySlots[Victim] := False;
    end;
    RegisterSlots[Best] := Slot;
    Result := Registers[Best];
    KeepRegs[Slot] := Result;
    DirtySlots[Slot] := False;
  end;

  function ReadPrivate(Slot, Scratch: Integer): Integer;
  begin
    Result := KeepRegs[Slot];
    if Result < 0 then
    begin
      var Later := Integer(NextUse[CurrentTerm + 1, Slot]);
      var T: PPS2VUWideLoopTerm := PPS2VUWideLoopTerm(PByte(Terms) + CurrentTerm * SizeOf(TPS2VUWideLoopTerm));
      if T.Destination = Cardinal(Slot * 64) then
        if T.Mask = $FFFF then
          Later := NeverUse
        else
          Later := CurrentTerm;
      if Later < Count then
        Result := ReserveSlot(Slot, Later, CurrentTerm, Protected);
      if Result < 0 then
      begin
        LoadRaw(Scratch, Slot * 64);
        Exit(Scratch);
      end;
      LoadRaw(Result, Slot * 64);
    end;
    Include(Protected, Slot);
  end;

  function ReadSource(Offset, Scratch: Integer): Integer;
  begin
    var Slot := Offset div 64;
    if Live <> nil then
      Exit(ReadPrivate(Slot, Scratch));
    Result := KeepRegs[Slot];
    if Result < 0 then
    begin
      LoadRaw(Scratch, Offset);
      Exit(Scratch);
    end;
    if not Known[Slot] then
    begin
      LoadRaw(Result, Offset);
      Known[Slot] := True;
    end;
  end;

  procedure EmitGather;
  const
    Bases: array[0..2] of TJitReg = (jrT0, jrT1, jrT2);
  var
    Strides: array[0..2] of Integer;
    Carried: Boolean;
    Finished: TJitLabel;

    procedure Variant(Count: Integer; Initial: Boolean);
    begin
      // R8 = live gather context. R9/R10 calculate the current span bases.
      if not Initial then
        J.Move(jw32, JT4, JMem(jrT3, 24));
      for var Span := 0 to High(Strides) do
        if Strides[Span] <> 0 then
        begin
          J.Move(jw64, JReg(Bases[Span]), JMem(jrT3, Span * 8));
          if not Initial then
          begin
            J.EmitX64Bytes([$45, $69, $D1]); // imul r10d, r9d, stride
            J.EmitX64DWord(Cardinal(Strides[Span]));
            J.Alu(jaAdd, jw64, JReg(Bases[Span]), JT5);
          end;
        end;
      for var K := 0 to GatherCount - 1 do
      begin
        var G: PPS2VUWideGatherInput := PPS2VUWideGatherInput(PByte(GatherInputs) + K * SizeOf(TPS2VUWideGatherInput));
        var Reg := KeepRegs[G.Slot div 64];
        if Initial and (G.Previous = 1) and (Count = 1) then
        begin
          if Reg >= 0 then
            WideEVEX(J, WideLoadCode, Reg, 0, 3, $80, 0, False, False, G.Slot, -1);
          Continue;
        end;
        if Reg < 0 then
          Reg := 0;
        var Last := G.Offset + (Count - 1 - G.Previous) * G.Stride;
        WideEVEX(J, WideBroadcastQuadCode, Reg, 0, G.Span, $80, 0, False, False, Last, -1);
        for var Lane := Count - 2 downto 0 do
          if Initial and (G.Previous = 1) and (Lane = 0) then
            WideEVEX(J, WideInsertQuadCode, Reg, Reg, 3, $80, 0, False, False, G.Slot, Lane)
          else
            WideEVEX(J, WideInsertQuadCode, Reg, Reg, G.Span, $80, 0, False, False,
              G.Offset + (Lane - G.Previous) * G.Stride, Lane);
        // The full gathered scratch is observable at any original refusal.
        WideEVEX(J, WideStoreCode, Reg, 0, 3, $80, 0, False, False, G.Slot, -1);
      end;
      J.Jump(Finished);
    end;

    procedure Counts(Initial: Boolean);
    var
      Targets: array[1..3] of TJitLabel;
    begin
      for var K := 1 to 3 do
      begin
        Targets[K] := J.NewLabel;
        J.Branch(jcEq, jw32, JMem(jrT3, 28), JImm(K), Targets[K]);
      end;
      Variant(4, Initial);
      for var K := 1 to 3 do
      begin
        J.Bind(Targets[K]);
        Variant(K, Initial);
      end;
    end;

  begin
    if GatherCount = 0 then
      Exit;
    FillChar(Strides, SizeOf(Strides), 0);
    Carried := False;
    for var K := 0 to GatherCount - 1 do
    begin
      var G: PPS2VUWideGatherInput := PPS2VUWideGatherInput(PByte(GatherInputs) + K * SizeOf(TPS2VUWideGatherInput));
      Strides[G.Span] := G.Stride;
      Carried := Carried or (G.Previous = 1);
      if KeepRegs[G.Slot div 64] >= 0 then
        Known[G.Slot div 64] := True;
    end;
    Finished := J.NewLabel;
    if Carried then
    begin
      var Initial := J.NewLabel;
      J.Branch(jcEq, jw32, JMem(jrT3, 24), JImm(0), Initial);
      Counts(False);
      J.Bind(Initial);
      Counts(True);
    end
    else
      Counts(False);
    J.Bind(Finished);
  end;

  procedure WritePrivate(Slot: Integer; Mask: Byte);
  begin
    var Later := Integer(NextUse[CurrentTerm + 1, Slot]);
    if Later = NeverUse then
    begin
      ReleaseSlot(Slot);
      Exit;
    end;
    var Reg := KeepRegs[Slot];
    if (Reg < 0) and (Later < Count) then
    begin
      Reg := ReserveSlot(Slot, Later, CurrentTerm + 1, []);
      if (Reg >= 0) and (Mask <> 0) then
        LoadRaw(Reg, Slot * 64);
    end;
    if Reg < 0 then
      StoreRaw(0, Slot * 64, Mask)
    else
    begin
      Vector(woMove, Reg, 0, 0, Mask);
      DirtySlots[Slot] := True;
    end;
  end;

  procedure WriteResult(Offset: Integer; Mask: Byte);
  begin
    var Slot := Offset div 64;
    if Live <> nil then
    begin
      WritePrivate(Slot, Mask);
      Exit;
    end;
    var Reg := KeepRegs[Slot];
    if Reg < 0 then
    begin
      StoreRaw(0, Offset, Mask);
      Exit;
    end;
    if (Mask <> 0) and not Known[Slot] then
      LoadRaw(Reg, Offset);
    Vector(woMove, Reg, 0, 0, Mask);
    Known[Slot] := True;
    Dirty := Dirty or KeepBits[Slot];
  end;

  procedure Flush(Mask: Cardinal);
  begin
    for var K := 0 to High(Keep) do
      if (Mask and (Cardinal(1) shl K)) <> 0 then
        StoreRaw(Registers[K], Keep[K] * 64);
  end;

  // Refusals see the original scratch contents at the exact guard. Each
  // emitted exit flushes only the versions written before that guard.
  function FailureLabel: TJitLabel;
  begin
    if Live <> nil then
      Exit(Failure);
    if Failures[Dirty] < 0 then
      Failures[Dirty] := J.NewLabel;
    Result := Failures[Dirty];
  end;

  procedure Constant(Reg, Index: Integer);
  begin
    var Disp := Integer(Constants[Index] - (J.Offset + 10));
    WideEVEX(J, WideBroadcastCode, Reg, 0, 5, 0, 0, False, False, Disp, -1); // RIP-relative dword
  end;

  procedure MaskAlu(Opcode, Dst, A, B: Byte);
  begin
    J.EmitX64Bytes([$C5, Byte($80 or ((not A and 15) shl 3) or 4), Opcode, Byte($C0 or (Dst shl 3) or B)]);
  end;

  procedure MaskIn(Value: Cardinal);
  begin
    // K3 is used for all lane writes. Its last immediate stays live until
    // DirectAdd uses it as a temporary comparison mask.
    if ActiveMask = Value then
      Exit;
    J.Move(jw32, JT0, JImm(Value));
    J.EmitX64Bytes([$C5, $F8, $92, $D8]); // kmovw k3, eax
    ActiveMask := Value;
  end;

  procedure MaskOut(Reg: Byte);
  begin
    J.EmitX64Bytes([$C5, $F8, $93, Byte($C0 or Reg)]); // kmovw eax, k
  end;

  procedure StoreMask(Reg: Byte; Offset: Integer);
  begin
    MaskOut(Reg);
    J.EmitX64Bytes([$66, $41, $89, $43, Byte(Offset)]); // mov [r11 + offset], ax
  end;

  procedure MaskTest(Reg: Byte; Cond: TJitCond; Target: TJitLabel);
  begin
    J.EmitX64Bytes([$C5, $F8, $98, Byte($C0 or (Reg shl 3) or Reg)]);
    J.BranchOnFlags(Cond, Target);
  end;

  // Two exponent-65 inputs leave at least exponent 3 before Booth
  // correction. A later multiply-add can reuse this input certificate,
  // so retain the stronger bound until the last such use.
  function NeedsNoLaterMargin(Source: Cardinal): Boolean;
  begin
    Result := False;
    if (Live = nil) or (Source = 32 * 64) then
      Exit;
    for var I := CurrentTerm to Count - 1 do
    begin
      var T: PPS2VUWideLoopTerm := PPS2VUWideLoopTerm(PByte(Terms) + I * SizeOf(TPS2VUWideLoopTerm));
      if (I > CurrentTerm) and ((T.Operation and 7) = 1) and ((T.SourceA = Source) or (T.SourceB = Source)) then
        Exit;
      if (T.Destination = Source) and (T.Mask = $FFFF) then
        Break;
    end;
    Result := True;
  end;

  procedure CheckRange(Reg: Integer; Mask, Source: Cardinal);
  begin
    if Mask = 0 then
      Exit;
    if Mask <> $FFFF then
      MaskIn(Mask);
    var Active := Byte(3 * Ord(Mask <> $FFFF));
    Vector(woAnd, 2, Reg, ZAbs);
    if NeedsNoLaterMargin(Source) then
    begin
      CheckProduct := True;
      var Disp := Integer(Constants[PlainMulMin] - (J.Offset + 10));
      WideEVEX(J, WideCodes[woSub], 3, 2, 5, 0, 0, False, False, Disp, -1, True);
      Disp := Integer(Constants[PlainMulSpan] - (J.Offset + 11));
      WideEVEX(J, WideCodes[woCompareUnsigned], 1, 3, 5, 0, Active, False, False, Disp, 6, True);
    end
    else
    begin
      Vector(woSub, 3, 2, ZMulMin);
      Vector(woCompareUnsigned, 1, 3, ZMulSpan, Active, False, False, 6);
    end;
    // Reject only nonzero magnitudes outside the requested interval.
    Vector(woTest, 1, 2, 2, 1);
    MaskTest(1, jcNe, FailureLabel);
  end;

  procedure Multiply(A, B: Integer);
  begin
    var Product := J.NewLabel;
    Vector(woTestNot, 1, A, ZMantissa);
    Vector(woTest, 1, A, ZExp, 1);
    Vector(woTest, 1, B, ZExp, 1);
    // B stays live for the Booth digits. Start the separately rounded
    // product before testing whether any lane needs a correction.
    Vector(woMulFloat, 0, A, B, 0, False, True);
    MaskTest(1, jcEq, Product);
    J.Branch(jcEq, jw8, JMem(jrT5, 0), JImm(0), Product);
    Shift(6, 3, B, 1);
    Shift(6, 4, B, 2);
    Vector(woLogic, 3, 4, B, 0, False, False, $2A);
    Vector(woTest, 1, 3, ZOdd, 1);
    Vector(woMaskToVector, 4, 0, 1);
    Vector(woAdd, 0, 0, 4);
    J.Bind(Product);
  end;

  // The PS2 adder has one guard bit. Do the same exponent clipping and
  // separate rounded addition as the original wide numerical runner.
  procedure ClipAdd(A, B: Integer);
  begin
    Vector(woCompareUnsigned, 1, 3, 2, 0, False, False, 6);
    Vector(woBlend, 4, A, B, 1);
    Vector(woBlend, 0, B, A, 1);
    Vector(woSub, 2, 2, 3);
    Vector(woAbs, 2, 0, 2);
    Shift(2, 1, 2, 23);
    Vector(woShiftLeftVariable, 3, ZGuard, 1);
    Shift(4, 3, 3, 8);
    Vector(woAnd, 0, 0, 3);
    Vector(woAddFloat, 0, 4, 0, 0, False, True);
  end;

  procedure Accumulate(Mask: Cardinal; Subtract: Boolean);
  begin
    if Subtract then
      Vector(woXor, 0, 0, ZSign);
    var Acc := ZACC;
    if Mask <> $FFFF then
    begin
      Acc := 1;
      Vector(woMove, Acc, 0, ZACC, 3, True);
    end;
    Vector(woAnd, 2, Acc, ZExp);
    Vector(woAnd, 3, 0, ZExp);
    if CheckProduct then
    begin
      // Check the actual corrected product before cancellation. A zero
      // product leaves ACC unchanged in magnitude.
      var Disp := Integer(Constants[ProductMin] - (J.Offset + 11));
      WideEVEX(J, WideCodes[woCompareUnsigned], 2, 3, 5, 0, 0, False, False, Disp, 1, True);
      Vector(woTest, 2, 3, 3, 2);
    end;
    Vector(woCompareUnsigned, 1, 2, ZAddMax, 0, False, False, 6);
    if CheckProduct then
      MaskAlu($45, 1, 1, 2);
    MaskTest(1, jcNe, FailureLabel);
    ClipAdd(Acc, 0);
  end;

  procedure DirectAdd(Mask: Cardinal; Subtract: Boolean);
  begin
    if Subtract then
      Vector(woXor, 1, 1, ZSign);
    if Mask <> $FFFF then
    begin
      MaskIn(Mask);
      Vector(woMove, 0, 0, 0, 3, True);
      Vector(woMove, 1, 0, 1, 3, True);
    end;
    Vector(woAnd, 2, 0, ZExp);
    Vector(woAnd, 3, 1, ZExp);
    VectorConstant(woSub, 4, 2, ZAddMin);
    VectorConstant(woCompareUnsigned, 1, 4, ZAddSpan, 6);
    Vector(woTest, 1, 2, 2, 1);
    VectorConstant(woSub, 4, 3, ZAddMin);
    VectorConstant(woCompareUnsigned, 3, 4, ZAddSpan, 6);
    ActiveMask := $FFFFFFFF;
    Vector(woTest, 3, 3, 3, 3);
    MaskAlu($45, 1, 1, 3);
    MaskTest(1, jcNe, FailureLabel);
    Vector(woCompareSigned, 1, 2, ZZero, 0, False, False, 0);
    Vector(woMaskToVector, 4, 0, 1);
    Vector(woLogic, 0, 4, ZSign, 0, False, False, $B0);
    Vector(woCompareSigned, 1, 3, ZZero, 0, False, False, 0);
    Vector(woMaskToVector, 4, 0, 1);
    Vector(woLogic, 1, 4, ZSign, 0, False, False, $B0);
    ClipAdd(0, 1);
  end;

  procedure Select(Maximum: Boolean);
  begin
    Shift(4, 2, 0, 31);
    Shift(2, 2, 2, 1);
    Vector(woXor, 0, 0, 2);
    Shift(4, 2, 1, 31);
    Shift(2, 2, 2, 1);
    Vector(woXor, 1, 1, 2);
    if Maximum then
      Vector(woMax, 0, 0, 1)
    else
      Vector(woMin, 0, 0, 1);
    Shift(4, 2, 0, 31);
    Shift(2, 2, 2, 1);
    Vector(woXor, 0, 0, 2);
  end;

  procedure Fixed;
  begin
    Vector(woAnd, 1, 0, ZExp);
    Vector(woCompareSigned, 1, 1, ZZero, 0, False, False, 0);
    VectorConstant(woCompareSigned, 2, 1, ZFixedLast, 6);
    Vector(woMaskToVector, 2, 0, 1);
    Vector(woMaskToVector, 1, 0, 2);
    Shift(4, 3, 0, 31);
    Vector(woXor, 3, 3, ZAbs);
    Vector(woAnd, 3, 3, 1);
    Vector(woOr, 2, 2, 1);
    Vector(woAndNot, 2, 2, 0);
    Vector(woFloatToInt, 0, 0, 2);
    Vector(woOr, 0, 0, 3);
  end;

begin
  J.Align(16);
  Result := J.Here;
  J.ForgetLabels;
  J.Enter;
  Failure := J.NewLabel;
  FillChar(KeepRegs, SizeOf(KeepRegs), $FF);
  FillChar(Known, SizeOf(Known), 0);
  FillChar(Failures, SizeOf(Failures), $FF);
  Dirty := 0;
  ActiveMask := $FFFFFFFF;
  if Live <> nil then
  begin
    PlanNextUse;
    GatherSlots := [];
    FillChar(RegisterSlots, SizeOf(RegisterSlots), $FF);
    FillChar(DirtySlots, SizeOf(DirtySlots), 0);
    for var K := 0 to GatherCount - 1 do
    begin
      var G: PPS2VUWideGatherInput := PPS2VUWideGatherInput(PByte(GatherInputs) + K * SizeOf(TPS2VUWideGatherInput));
      Include(GatherSlots, G.Slot div 64);
    end;
  end;
  for var K := 0 to High(Keep) do
    if (Live = nil) or (Keep[K] in GatherSlots) then
    begin
      KeepRegs[Keep[K]] := Registers[K];
      KeepBits[Keep[K]] := Cardinal(1) shl K;
      if Live <> nil then
        RegisterSlots[K] := Keep[K];
    end;
  for var K := 0 to PlainMulMin - 1 do
  begin
    var Reg := ZExp + K;
    if Reg >= ZZero then
      Inc(Reg, 2);
    var Retained := False;
    for var R in Registers do
      Retained := Retained or (R = Reg);
    if not Retained then
      Constant(Reg, K);
  end;
  Vector(woXor, ZZero, ZZero, ZZero);
  Vector(woXor, ZACC, ZACC, ZACC);
  for var K := 4 to 7 do
    MaskAlu($47, K, K, K);
  EmitGather;
  J.Move(jw64, JT5, JImm(NativeInt(@PS2MulLostBit)));
  if Compact then
    J.Move(jw64, JT6, JMem(jrCtx, 8));
  for var I := 0 to Count - 1 do
  begin
    var T: PPS2VUWideLoopTerm := PPS2VUWideLoopTerm(PByte(Terms) + I * SizeOf(TPS2VUWideLoopTerm));
    var Kind := T.Operation and 7;
    CurrentTerm := I;
    CheckProduct := False;
    Protected := [];
    var A := ReadSource(T.SourceA, 0);
    var B := 1;
    if not (Kind in [4, 5, 6]) then
    begin
      B := ReadSource(T.SourceB, 1);
      if Kind in [0, 1] then
      begin
        CheckRange(A, T.CheckA, T.SourceA);
        CheckRange(B, T.CheckB, T.SourceB);
      end;
      if T.Broadcast < 4 then
      begin
        Vector(woShuffle, 1, 0, B, 0, False, False, T.Broadcast * $55);
        B := 1;
      end;
    end;
    if not (Kind in [0, 1]) then
    begin
      if A <> 0 then
        Vector(woMove, 0, 0, A);
      if B <> 1 then
        Vector(woMove, 1, 0, B);
    end;
    case Kind of
      0, 1:
        begin
          if T.Mask <> $FFFF then
          begin
            MaskIn(T.Mask);
            Vector(woMove, 0, 0, A, 3, True);
            Vector(woMove, 1, 0, B, 3, True);
            A := 0;
            B := 1;
          end;
          Multiply(A, B);
          if Kind = 1 then
            Accumulate(T.Mask, (T.Operation and 8) <> 0);
        end;
      2, 3:
        Select(Kind = 3);
      4:
        Fixed;
      6:
        begin
          Vector(woIntToFloat, 0, 0, 0);
          VectorConstant(woMulFloat, 0, 0, ZOneFloat);
        end;
      7:
        DirectAdd(T.Mask, (T.Operation and 8) <> 0);
    end;
    if Kind in [0, 1, 7] then
    begin
      if T.Mask = $FFFF then
      begin
        Vector(woTestNot, 6, 0, ZAbs);
        Vector(woVectorToMask, 7, 0, 0);
      end
      else
      begin
        MaskIn(T.Mask);
        Vector(woTestNot, 6, 0, ZAbs, 3);
        Vector(woVectorToMask, 2, 0, 0);
        MaskAlu($41, 7, 2, 3);
      end;
      MaskAlu($45, 4, 4, 6);
      MaskAlu($45, 5, 5, 7);
      if Compact and (FinalTerms = nil) then
      begin
        StoreMask(6, 0);
        StoreMask(7, 2);
      end;
    end
    else
    begin
      if Compact and (FinalTerms = nil) then
        J.Move(jw32, JMem(jrT6, 0), JImm(0));
      if (T.Mask <> $FFFF) and (T.Destination <> $FFFFFFFF) then
        MaskIn(T.Mask);
    end;
    // Capture only the flag events used by the final four physical slots.
    // Sticky masks have already accumulated every earlier arithmetic term.
    if Compact and (FinalTerms <> nil) then
      for var K := 0 to High(FinalTerms^) do
        if FinalTerms^[K] = I then
        begin
          var Offset := K * SizeOf(TPS2VUWideFinalWord);
          if Kind in [0, 1, 7] then
          begin
            StoreMask(6, Offset);
            StoreMask(7, Offset + 2);
          end
          else
            J.Move(jw32, JMem(jrT6, Offset), JImm(0));
          StoreMask(4, Offset + 4);
          StoreMask(5, Offset + 6);
        end;
    if T.Destination <> $FFFFFFFF then
    begin
      var Mask := Byte(3 * Ord(T.Mask <> $FFFF));
      if T.Destination = 32 * 64 then
        Vector(woMove, ZACC, 0, 0, Mask)
      else
        WriteResult(T.Destination, Mask);
    end;
    if Compact and (FinalTerms = nil) then
      J.Alu(jaAdd, jw64, JT6, JImm(4));
  end;
  if Live = nil then
    Flush(Dirty)
  else
    for var K := 0 to High(Registers) do
    begin
      var Slot := RegisterSlots[K];
      if (Slot >= 0) and DirtySlots[Slot] and (Slot in Live^) then
        StoreRaw(Registers[K], Slot * 64);
    end;
  for var K := 0 to 3 do
  begin
    MaskOut(K + 4);
    J.EmitX64Bytes([$66, $89, $46, Byte(K * 2)]); // mov [rsi + offset], ax
  end;
  if Compact then
    WideEVEX(J, WideStoreCode, ZACC, 0, 6, $80, 0, False, False, 16, -1); // RSI = Context
  J.EmitX64Bytes([$C5, $F8, $77]); // vzeroupper
  J.Leave(JImm(1));
  for var K := 0 to High(Failures) do
    if Failures[K] >= 0 then
    begin
      J.Bind(Failures[K]);
      Flush(K);
      J.Jump(Failure);
    end;
  J.Bind(Failure);
  J.EmitX64Bytes([$C5, $F8, $77]);
  J.Leave(JImm(0));
end;

function PS2CreateWideKernel(Terms: PPS2VUWideLoopTerm; Count: Integer;
  FinalTerms: PPS2VUWideFinalTerms; GatherInputs: PPS2VUWideGatherInput;
  GatherCount: Integer; Live: PPS2VUWideLivePlan): TPS2VUWideKernel;
begin
  Result := nil;
  if not VectorAVX512 or (Terms = nil) or (Count < 1) or (Count > 144) then
    Exit;
  for var I := 0 to Count - 1 do
  begin
    var T: PPS2VUWideLoopTerm := PPS2VUWideLoopTerm(PByte(Terms) + I * SizeOf(TPS2VUWideLoopTerm));
    if (T.SourceA >= 73 * 64) or (T.SourceA and 63 <> 0) or
      (not ((T.Operation and 7) in [4, 5, 6]) and ((T.SourceB >= 73 * 64) or (T.SourceB and 63 <> 0))) or
      ((T.Destination <> $FFFFFFFF) and ((T.Destination >= 73 * 64) or (T.Destination and 63 <> 0))) or
      (T.Operation > 15) or (T.Broadcast > 4) or (T.Mask = 0) or (T.Mask > $FFFF) or
      (T.CheckA > $FFFF) or (T.CheckB > $FFFF) then
      Exit;
  end;
  if FinalTerms <> nil then
    for var Term in FinalTerms^ do
      if (Term < 0) or (Term >= Count) then
        Exit;
  if (GatherCount < 0) or (GatherCount > 32) or ((GatherCount > 0) and (GatherInputs = nil)) then
    Exit;
  var GatherStrides: array[0..2] of Integer;
  FillChar(GatherStrides, SizeOf(GatherStrides), 0);
  for var K := 0 to GatherCount - 1 do
  begin
    var G: PPS2VUWideGatherInput := PPS2VUWideGatherInput(PByte(GatherInputs) + K * SizeOf(TPS2VUWideGatherInput));
    if (G.Slot < 0) or (G.Slot >= 73 * 64) or ((G.Slot and 63) <> 0) or
      (G.Offset < 0) or (G.Offset > $3FFF) or ((G.Offset and 15) <> 0) or
      (G.Stride < 16) or (G.Stride > $4000) or ((G.Stride and 15) <> 0) or
      not (G.Previous in [0, 1]) or not (G.Span in [0, 1, 2]) then
      Exit;
    if (GatherStrides[G.Span] <> 0) and (GatherStrides[G.Span] <> G.Stride) then
      Exit;
    GatherStrides[G.Span] := G.Stride;
  end;
  var Kernel := TPS2VUWideKernel.Create;
  Kernel.FHasGather := GatherInputs <> nil;
  try
    try
      Kernel.FAsm := CreateJitSealableAsm(Count * 1024 + 4096 + GatherCount * 768);
      if Kernel.FAsm = nil then
        Exit;
      var J := Kernel.FAsm;
      var Constants: array[0..ProductMin] of NativeInt;
      var Raw: array[0..ProductMin] of Cardinal;
      Raw[0] := CExpMask[0];
      Raw[1] := CLoopMulMin;
      Raw[2] := CLoopMulSpan or CMantissa[0];
      Raw[3] := CWideAddMax;
      Raw[4] := CSignMask[0];
      Raw[5] := CGuardSeed[0];
      Raw[6] := CAbsMask[0];
      Raw[7] := CMantissa[0];
      Raw[8] := COddBits[0];
      Raw[9] := CWideFixedLast;
      Raw[10] := CWideOneFloat;
      Raw[11] := CWideAddSpan;
      Raw[12] := CWideAddMin;
      Raw[PlainMulMin] := 65 shl 23;
      Raw[PlainMulSpan] := ((189 - 65) shl 23) or CMantissa[0];
      Raw[ProductMin] := 26 shl 23;
      for var I := 0 to High(Raw) do
      begin
        Constants[I] := J.Offset;
        J.EmitX64DWord(Raw[I]);
      end;
      var KeepScores: TArray<Integer>;
      var Keep := PlanWideKeep(Terms, Count, 11, KeepScores);
      var Registers := PlanWideRegisters(Terms, Count, KeepScores);
      SetLength(Keep, Length(Registers));
      var PlainLive, CompactLive: PPS2VUWideLiveSlots;
      PlainLive := nil;
      CompactLive := nil;
      if Live <> nil then
      begin
        PlainLive := @Live.Plain;
        CompactLive := @Live.Compact;
      end;
      Kernel.FPlain := CompileWideBody(J, Terms, Count, Constants, Keep, Registers, False, nil, GatherInputs, GatherCount, PlainLive);
      Kernel.FCompact := CompileWideBody(J, Terms, Count, Constants, Keep, Registers, True, FinalTerms, GatherInputs, GatherCount, CompactLive);
      J.Publish;
      Result := Kernel;
      Kernel := nil;
    except
      on EOSError do
        Exit;
      on EOutOfMemory do
        Exit;
    end;
  finally
    Kernel.Free;
  end;
end;

destructor TPS2VUWideKernel.Destroy;
begin
  FAsm.Free;
  inherited;
end;

function TPS2VUWideKernel.Run(VF: PPS2VUWideVF; var Context: TPS2VUWideCompactContext;
  Gather: PPS2VUWideGatherContext): Boolean;
begin
  if FHasGather <> (Gather <> nil) then
    Exit(False);
  if FHasGather and ((Gather.First < 0) or (Gather.First > 1023) or not (Gather.Count in [1, 2, 3, 4])) then
    Exit(False);
  var Entry := FPlain;
  if Context.Words <> nil then
    Entry := FCompact;
  Result := FAsm.Invoke(Entry, NativeUInt(VF), NativeUInt(@Context), NativeUInt(Gather), 0) <> 0;
end;
{$ENDIF}

function PS2WideLoopRun(VF: PPS2VUWideVF; Terms: PPS2VUWideLoopTerm; Count: Integer; var Flags: TPS2VUWideLoopFlags): Boolean;
begin
  Result := False;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 and (VF <> nil) and (Terms <> nil) and (Count > 0) then
  begin
    var Context: TPS2VUWideCompactContext;
    Context.Words := nil;
    Result := WideLoopRun(VF, Terms, Count, @Context);
    if Result then
      Flags := Context.Flags;
  end;
{$ENDIF}
end;

function PS2WideLoopCompact(VF: PPS2VUWideVF; Terms: PPS2VUWideLoopTerm; Count: Integer; var Context: TPS2VUWideCompactContext): Boolean;
begin
  Result := False;
{$IFDEF PS2_VU_SSE}
  Assert(NativeInt(@Context.Words) - NativeInt(@Context) = 8);
  Assert(NativeInt(@Context.ACC) - NativeInt(@Context) = 16);
  if VectorAVX512 and (VF <> nil) and (Terms <> nil) and (Count > 0) and (Context.Words <> nil) then
    Result := WideLoopRun(VF, Terms, Count, @Context);
{$ENDIF}
end;

function PS2MixedNumericalRun(VF: PPS2Reg128; Terms: PPS2VUWideLoopTerm; Count: Integer; var Flags: TPS2VUWideLoopFlags): Boolean;
begin
  Result := False;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 and (VF <> nil) and (Terms <> nil) and (Count > 0) then
    Result := RegionNumericalRun(VF, Terms, Count, @Flags);
{$ENDIF}
end;

// Rename register versions before grouping independent operations. Each
// original source, including ACC and the old masked destination, has one version.
function PS2PlanMixedWaves(const Terms: array of TPS2VUWideLoopTerm; out Plan: TPS2VUNumericalWavePlan): Boolean;
const
  ZeroReg = 38;
  FirstVersion = 39;
  FirstOutput = 40;
  MaxWaves = 24;
type
  TInputs = record
    A, B, ACC, Previous: Integer;
  end;
var
  Version: array[0..37] of Integer;
  Slots: array[0..86] of Integer;
  Inputs: array[0..47] of TInputs;
  Alias: array[0..47] of Integer;
  Ready: array[0..47] of Boolean;
  Counts: array[0..7] of Integer;
  Waves: TArray<TPS2VUNumericalWave>;
begin
  Plan := Default(TPS2VUNumericalWavePlan);
  for var R := 0 to High(Plan.Output) do
    Plan.Output[R] := R;
  Result := False;
  if (Length(Terms) < 8) or (Length(Terms) > Length(Inputs)) then
    Exit;
  for var R := 0 to High(Version) do
    Version[R] := R;
  for var R := 0 to ZeroReg do
    Slots[R] := R * 16;
  for var R := FirstVersion to High(Slots) do
    Slots[R] := -1;
  var LastMath := -1;
  for var I := 0 to High(Terms) do
  begin
    var T := Terms[I];
    var Operation := T.Operation and 7;
    if (T.Mask = 0) or (T.Mask > 15) or ((T.Operation and not (7 or PS2VUNumericalDiscardInactive)) <> 0) or (T.Broadcast > 5)
      or ((T.Broadcast = 5) and (Operation <> 5))
      or ((T.Mask <> 15) and (Operation in [4, 6])) then
      Exit;
    Inputs[I].A := Version[T.SourceA div 16];
    Alias[I] := -1;
    // A complete copy is an immutable version alias, not a numerical
    // operation or a new scratch store. A rotation or masked copy still
    // creates its own result and retains the old-destination dependency.
    if (Operation = 5) and (T.Mask = 15) and (T.Broadcast <> 5) then
      Alias[I] := Inputs[I].A;
    Inputs[I].B := ZeroReg;
    Inputs[I].ACC := ZeroReg;
    Inputs[I].Previous := ZeroReg;
    if (T.Mask <> 15) and ((T.Operation and PS2VUNumericalDiscardInactive) = 0) and (T.Destination <> $FFFFFFFF) then
      Inputs[I].Previous := Version[T.Destination div 16];
    if not (Operation in [4, 5, 6]) then
      Inputs[I].B := Version[T.SourceB div 16];
    if Operation = 1 then
      Inputs[I].ACC := Version[32];
    if Operation in [0, 1, 7] then
      LastMath := I;
    if T.Destination <> $FFFFFFFF then
      if Alias[I] >= 0 then
        Version[T.Destination div 16] := Alias[I]
      else
        Version[T.Destination div 16] := FirstVersion + I;
  end;
  SetLength(Waves, MaxWaves);
  var Done := 0;
  var WaveCount := 0;
  while Done < Length(Terms) do
  begin
    for var I := 0 to High(Terms) do
      if (Alias[I] >= 0) and (Slots[FirstVersion + I] < 0) and (Slots[Alias[I]] >= 0) then
      begin
        Slots[FirstVersion + I] := Slots[Alias[I]];
        Inc(Done);
      end;
    if Done = Length(Terms) then
      Break;
    if WaveCount = MaxWaves then
      Exit;
    FillChar(Counts, SizeOf(Counts), 0);
    for var I := 0 to High(Terms) do
    begin
      Ready[I] := (Alias[I] < 0) and (Slots[FirstVersion + I] < 0) and (Slots[Inputs[I].A] >= 0)
        and (Slots[Inputs[I].B] >= 0) and (Slots[Inputs[I].ACC] >= 0)
        and (Slots[Inputs[I].Previous] >= 0);
      if Ready[I] then
        Inc(Counts[Terms[I].Operation and 7]);
    end;
    var Best := 0;
    var Kind := 0;
    for var I := 0 to High(Terms) do
      if Ready[I] and (Counts[Terms[I].Operation and 7] > Best) then
      begin
        Kind := Terms[I].Operation and 7;
        Best := Counts[Kind];
        if Best >= 4 then
          Break;
      end;
    if Best = 0 then
      Exit;
    var W: PPS2VUNumericalWave := @Waves[WaveCount];
    W.Operation := Kind;
    W.LastShift := $FFFFFFFF;
    for var G := 0 to 3 do
    begin
      W.SourceA[G] := ZeroReg * 16;
      W.SourceB[G] := ZeroReg * 16;
      W.ACC[G] := ZeroReg * 16;
      W.Previous[G] := ZeroReg * 16;
    end;
    for var F := 0 to 15 do
      W.Shuffle[F] := F;
    var Group := 0;
    for var I := 0 to High(Terms) do
      if Ready[I] and ((Terms[I].Operation and 7) = Cardinal(Kind)) then
      begin
        var T := Terms[I];
        W.SourceA[Group] := Slots[Inputs[I].A];
        W.SourceB[Group] := Slots[Inputs[I].B];
        W.ACC[Group] := Slots[Inputs[I].ACC];
        W.Previous[Group] := Slots[Inputs[I].Previous];
        W.CheckA := W.CheckA or (T.CheckA shl (Group * 4));
        W.CheckB := W.CheckB or (T.CheckB shl (Group * 4));
        W.Present := W.Present or (Cardinal(15) shl (Group * 4));
        W.Active := W.Active or (T.Mask shl (Group * 4));
        if (T.Mask <> 15) and ((T.Operation and PS2VUNumericalDiscardInactive) = 0) then
          W.Merge := 1;
        if (Kind = 5) and (T.Broadcast = 5) then
        begin
          W.Common := W.Common or 8;
          for var F := 0 to 3 do
            W.Shuffle[Group * 4 + F] := Group * 4 + ((F + 1) and 3);
        end
        else if (Kind <> 5) and (T.Broadcast < 4) then
        begin
          W.Common := W.Common or 8;
          for var F := 0 to 3 do
            W.Shuffle[Group * 4 + F] := Cardinal(Group * 4) + T.Broadcast;
        end;
        if I = LastMath then
          W.LastShift := Group * 4;
        Slots[FirstVersion + I] := (FirstOutput + WaveCount * 4 + Group) * 16;
        Inc(Done);
        Inc(Group);
        if Group = 4 then
          Break;
      end;
    if Group = 4 then
    begin
      if (W.SourceA[0] = W.SourceA[1]) and (W.SourceA[0] = W.SourceA[2]) and (W.SourceA[0] = W.SourceA[3]) then
        W.Common := W.Common or 1;
      if (W.SourceA[1] = W.SourceA[0] + 16) and (W.SourceA[2] = W.SourceA[0] + 32)
        and (W.SourceA[3] = W.SourceA[0] + 48) then
        W.Common := W.Common or 16;
      if (W.SourceB[0] = W.SourceB[1]) and (W.SourceB[0] = W.SourceB[2]) and (W.SourceB[0] = W.SourceB[3]) then
        W.Common := W.Common or 2;
      if (W.SourceB[1] = W.SourceB[0] + 16) and (W.SourceB[2] = W.SourceB[0] + 32)
        and (W.SourceB[3] = W.SourceB[0] + 48) then
        W.Common := W.Common or 32;
      if (W.ACC[0] = W.ACC[1]) and (W.ACC[0] = W.ACC[2]) and (W.ACC[0] = W.ACC[3]) then
        W.Common := W.Common or 4;
      if (W.ACC[1] = W.ACC[0] + 16) and (W.ACC[2] = W.ACC[0] + 32)
        and (W.ACC[3] = W.ACC[0] + 48) then
        W.Common := W.Common or 64;
    end;
    Inc(WaveCount);
  end;
  if (WaveCount = 0) or (Length(Terms) - WaveCount < 4) then
    Exit;
  SetLength(Waves, WaveCount);
  Plan.Waves := Waves;
  for var I := 0 to High(Terms) do
    Plan.TermOutput[I] := Slots[FirstVersion + I] div 16;
  for var R := 0 to High(Plan.Output) do
    Plan.Output[R] := Slots[Version[R]] div 16;
  Result := True;
end;


function PS2MixedWaveRun(VF: PPS2Reg128; const Plan: TPS2VUNumericalWavePlan; var Flags: TPS2VUWideLoopFlags): Boolean;
begin
  Result := False;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 and (VF <> nil) and (Length(Plan.Waves) > 0) then
    Result := NumericalWaveRun(VF, @Plan.Waves[0], Length(Plan.Waves), @Flags);
{$ENDIF}
end;

procedure PS2VertexFlagWords(Values: PPS2Reg128; Flags: PCardinal; Count: Integer);
begin
  Assert((Count >= 0) and ((Count and 3) = 0));
  if Count <= 0 then
    Exit;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 then
  begin
    VertexFlagWords(Values, Flags, Count);
    Exit;
  end;
{$ENDIF}
  for var I := 0 to Count - 1 do
  begin
    var WordFlags: Cardinal := 0;
    for var K := 0 to 3 do
    begin
      var V := Values^.UW[K];
      if (V and $7FFFFFFF) = 0 then
        WordFlags := WordFlags or (Cardinal(1) shl K) or (Cardinal(1) shl (11 - K));
      if (V shr 31) <> 0 then
        WordFlags := WordFlags or (Cardinal(1) shl (4 + K)) or (Cardinal(1) shl (15 - K));
    end;
    Flags^ := WordFlags;
    Inc(Values);
    Inc(Flags);
  end;
end;

function PS2VertexBatchRun(Input: PPS2VUVertexSources; Outputs: PPS2Reg128; PreviousQ: Cardinal): Boolean;
begin
  Result := False;
{$IFDEF PS2_VU_SSE}
  if VectorAVX512 and (Input <> nil) and (Outputs <> nil) then
    Result := VertexBatchRun(Input, Outputs, PreviousQ);
{$ENDIF}
end;

function PS2RegisterAccModel(Subtract: Boolean): Pointer;
begin
  if Subtract then
    Result := @ModelMsubRegisters
  else
    Result := @ModelMaddRegisters;
end;

function PS2RegisterSelectNative(Maximum: Boolean): Pointer;
begin
  Result := nil;
  {$IFDEF PS2_VU_SSE}
  // Reuse the existing conservative native-vector availability gate. AVX2
  // hosts have the SSE4.1 signed min/max operations; old backends stay scalar.
  if VectorAVX2 then
    if Maximum then
      Result := @MaxRegisters
    else
      Result := @MinRegisters;
  {$ENDIF}
end;

function PS2RegisterSelectModel(Maximum: Boolean): Pointer;
begin
  if Maximum then
    Result := @ModelMaxRegisters
  else
    Result := @ModelMinRegisters;
end;

function PS2RegisterMathNative(Kind: TPS2RegisterMath): Pointer;
begin
  Result := nil;
  {$IFDEF PS2_VU_SSE}
  if VectorAVX2 then
    case Kind of
      vrmAdd:
        Result := @AddRegisters;
      vrmMul:
        Result := @MulRegisters;
    end;
  {$ENDIF}
end;

function PS2RegisterMathNativeFor(Kind: TPS2RegisterMath; Mode: TRoundingMode): Pointer;
begin
  Result := nil;
  {$IFDEF PS2_VU_SSE}
  if VectorAVX2 then
    case Kind of
      vrmAdd:
        case Mode of
          rmTruncate:
            if VectorAVX512 then
              Result := @AddGuardRZ512
            else
              Result := @AddRegistersRZ;
          rmNearest:
            if VectorAVX512 then
              Result := @AddRegistersRN512
            else
              Result := @AddRegistersRN;
        else
          Result := @RegisterAddExact;
        end;
      vrmMul:
        case Mode of
          rmTruncate:
            if VectorAVX512 then
              Result := @MulRegistersRZ512
            else
              Result := @MulRegistersRZ;
          rmNearest:
            if VectorAVX512 then
              Result := @MulRegistersRN512
            else if VectorFMA then
              Result := @MulRegistersRN
            else
              Result := @RegisterMulExact;
        else
          Result := @RegisterMulExact;
        end;
    end;
  {$ENDIF}
end;

function PS2RegisterMathModel(Kind: TPS2RegisterMath): Pointer;
begin
  case Kind of
    vrmAdd:
      Result := @ModelAddRegisters;
    vrmMul:
      Result := @ModelMulRegisters;
  else
    Result := nil;
  end;
end;

initialization
  {$IFDEF PS2_VU_SSE}
  Mul4Proc := PS2Mul4SSE2;
  Add4Proc := PS2Add4SSE2;
  {$IFNDEF PS2_FORCE_SSE2}
  VectorAVX2 := HostAVX2;
  VectorFMA := VectorAVX2 and HostFMA;
  HostHasAVX512 := VectorFMA and HostAVX512;
  VectorAVX512 := HostHasAVX512;
  if VectorAVX2 then
  begin
    Mul4Proc := PS2Mul4Common;
    Add4Proc := PS2Add4Common;
  end;
  {$ENDIF}
  {$ENDIF}

end.

