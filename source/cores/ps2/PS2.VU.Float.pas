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
  System.Math, PS2.Types;

type
  TPS2RegisterMath = (vrmAdd, vrmMul);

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
  PS2.EE.CPU;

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
  C64Field: array[0..3] of Cardinal = (64 shl 23, 64 shl 23, 64 shl 23, 64 shl 23);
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
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpeqd xmm4, xmm2, [rip + CExpMask]
        vpcmpeqd xmm5, xmm3, [rip + CExpMask]
        vpor    xmm4, xmm4, xmm5
        vptest  xmm4, xmm4                    // an exponent 255
        jnz     @@No
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm4, xmm2, xmm5            // exponent 0: zero, its sign kept
        vpternlogd xmm0, xmm4, [rip + CSignMask], $B0
        vpcmpeqd xmm5, xmm3, xmm5
        vpternlogd xmm1, xmm5, [rip + CSignMask], $B0
        vpor    xmm4, xmm4, xmm5                // either operand zero
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]
        vpcmpgtd xmm3, xmm2, [rip + C252]
        vmovdqu xmm5, [rip + C64]
        vpcmpgtd xmm5, xmm5, xmm2
        vpor    xmm3, xmm3, xmm5
        vpandn  xmm3, xmm4, xmm3              // the product's exponent out of range
        vptest  xmm3, xmm3
        jnz     @@No
  // A lane of A with mantissa 0 (neither operand zero) may lose the
  // multiplier's bit.
        vptestnmd k1, xmm0, [rip + CMantissa]
        vptestnmd k2, xmm4, xmm4
        kandw   k1, k1, k2
        kortestw k1, k1
        jnz     @@Lost

@@Plain:
  // vmulps zmm0, zmm0, zmm1, {rz-sae} (the assembler omits the rounding).
        db      $62, $F1, $7C, $78, $59, $C1
        XOR     eax, eax
        vzeroupper
        ret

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
        vpcmpud k1, xmm4, [rip + C252Field], 6   // the larger exponent above 252
        vptestmd k2, xmm4, xmm4
        vpcmpud k3, xmm4, [rip + C64Field], 1    // or below 64 (not both 0)
        kandw   k3, k3, k2
        korw    k1, k1, k3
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
        vpsubd  xmm1, xmm1, [rip + COne]
        vpxor   xmm2, xmm2, xmm2
        vpmaxsd xmm1, xmm1, xmm2             // D: S's bits below L's guard bit
        vpcmpgtd xmm2, xmm1, [rip + C23]     // all of S where D > 23
        vpcmpeqd xmm3, xmm3, xmm3
        vpsllvd xmm3, xmm3, xmm1
        vpternlogd xmm0, xmm3, xmm2, $40     // S and (-1 shl D), not where D > 23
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

// The fallback's Context survives the product call, and its O/U groups
// survive the add. Inputs whose exponent is zero may already be sanitized.
function RegisterMaddExact(Context: Pointer): NativeUInt;
asm
        .       PARAMS 1
        .       PUSHNV RBX
        .       PUSHNV RSI
        mov     rsi, rcx
        call    RegisterMulExact
        mov     ebx, eax
        vmovdqa xmm1, xmm0
        vmovdqu xmm0, [rsi]
        call    RegisterAddExact
        OR      eax, ebx
end;

function MaddRegistersRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpeqd xmm4, xmm2, [rip + CExpMask]
        vpcmpeqd xmm5, xmm3, [rip + CExpMask]
        vpor    xmm4, xmm4, xmm5
        vptest  xmm4, xmm4                    // an exponent 255
        jnz     @@No
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm4, xmm2, xmm5            // exponent 0: zero, its sign kept
        vpternlogd xmm0, xmm4, [rip + CSignMask], $B0
        vpcmpeqd xmm5, xmm3, xmm5
        vpternlogd xmm1, xmm5, [rip + CSignMask], $B0
        vpor    xmm4, xmm4, xmm5                // either operand zero
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]
        vpcmpgtd xmm3, xmm2, [rip + C252]
        vmovdqu xmm5, [rip + C64]
        vpcmpgtd xmm5, xmm5, xmm2
        vpor    xmm3, xmm3, xmm5
        vpandn  xmm3, xmm4, xmm3              // the product's exponent out of range
        vptest  xmm3, xmm3
        jnz     @@No
  // A lane of A with mantissa 0 (neither operand zero) may lose the
  // multiplier's bit.
        vptestnmd k1, xmm0, [rip + CMantissa]
        vptestnmd k2, xmm4, xmm4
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

@@No:
        vzeroupper
        jmp     RegisterMaddExact

@@Add:
        vmovdqa xmm1, xmm0
        vmovdqu xmm0, [rcx]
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
        vpsubd  xmm1, xmm1, [rip + COne]
        vpxor   xmm2, xmm2, xmm2
        vpmaxsd xmm1, xmm1, xmm2             // D: S's bits below L's guard bit
        vpcmpgtd xmm2, xmm1, [rip + C23]     // all of S where D > 23
        vpcmpeqd xmm3, xmm3, xmm3
        vpsllvd xmm3, xmm3, xmm1
        vpternlogd xmm0, xmm3, xmm2, $40     // S and (-1 shl D), not where D > 23
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        XOR     eax, eax
        vzeroupper
        ret

@@AddSlow:
        vzeroupper
        jmp     RegisterAddExact
end;

function RegisterMsubExact(Context: Pointer): NativeUInt;
asm
        .       PARAMS 1
        .       PUSHNV RBX
        .       PUSHNV RSI
        mov     rsi, rcx
        call    RegisterMulExact
        mov     ebx, eax
        vxorps  xmm0, xmm0, [rip + CSignMask]
        vmovdqa xmm1, xmm0
        vmovdqu xmm0, [rsi]
        call    RegisterAddExact
        OR      eax, ebx
end;

function MsubRegistersRN512(Context: Pointer): NativeUInt;
asm
        .       NOFRAME
        vpand   xmm2, xmm0, [rip + CExpMask]
        vpand   xmm3, xmm1, [rip + CExpMask]
        vpcmpeqd xmm4, xmm2, [rip + CExpMask]
        vpcmpeqd xmm5, xmm3, [rip + CExpMask]
        vpor    xmm4, xmm4, xmm5
        vptest  xmm4, xmm4                    // an exponent 255
        jnz     @@No
        vpxor   xmm5, xmm5, xmm5
        vpcmpeqd xmm4, xmm2, xmm5            // exponent 0: zero, its sign kept
        vpternlogd xmm0, xmm4, [rip + CSignMask], $B0
        vpcmpeqd xmm5, xmm3, xmm5
        vpternlogd xmm1, xmm5, [rip + CSignMask], $B0
        vpor    xmm4, xmm4, xmm5                // either operand zero
        vpsrld  xmm2, xmm2, 23
        vpsrld  xmm3, xmm3, 23
        vpaddd  xmm2, xmm2, xmm3
        vpsubd  xmm2, xmm2, [rip + C127]
        vpcmpgtd xmm3, xmm2, [rip + C252]
        vmovdqu xmm5, [rip + C64]
        vpcmpgtd xmm5, xmm5, xmm2
        vpor    xmm3, xmm3, xmm5
        vpandn  xmm3, xmm4, xmm3              // the product's exponent out of range
        vptest  xmm3, xmm3
        jnz     @@No
  // A lane of A with mantissa 0 (neither operand zero) may lose the
  // multiplier's bit.
        vptestnmd k1, xmm0, [rip + CMantissa]
        vptestnmd k2, xmm4, xmm4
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

@@No:
        vzeroupper
        jmp     RegisterMsubExact

@@Add:
        vxorps  xmm0, xmm0, [rip + CSignMask]
        vmovdqa xmm1, xmm0
        vmovdqu xmm0, [rcx]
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
        vpsubd  xmm1, xmm1, [rip + COne]
        vpxor   xmm2, xmm2, xmm2
        vpmaxsd xmm1, xmm1, xmm2             // D: S's bits below L's guard bit
        vpcmpgtd xmm2, xmm1, [rip + C23]     // all of S where D > 23
        vpcmpeqd xmm3, xmm3, xmm3
        vpsllvd xmm3, xmm3, xmm1
        vpternlogd xmm0, xmm3, xmm2, $40     // S and (-1 shl D), not where D > 23
  // vaddps zmm0, zmm4, zmm0, {rz-sae}
        db      $62, $F1, $5C, $78, $58, $C0
        XOR     eax, eax
        vzeroupper
        ret

@@AddSlow:
        vzeroupper
        jmp     RegisterAddExact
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

