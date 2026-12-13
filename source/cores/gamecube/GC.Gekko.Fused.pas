unit GC.Gekko.Fused;

interface

// Operands are finite binary64 encodings. Single results are returned as
// binary32 bits in the low word. Inputs retain their binary64 exponent range.
function GekkoFusedFinite(A, B, C: UInt64; SinglePrecision, MultiplyOnly: Boolean; Mode: Cardinal; out Inexact, RoundedUp: Boolean): UInt64;

function GekkoRoundSingle(Bits: UInt64; Mode: Cardinal; out Inexact, RoundedUp: Boolean): Cardinal;

function GekkoDivideFinite(A, B: UInt64; Mode: Cardinal): UInt64;

implementation

{$OVERFLOWCHECKS OFF}
{$RANGECHECKS OFF}

type
  TWide = record
    Lo, Hi: UInt64;
  end;

  TTerm = record
    Magnitude: TWide;
    Scale: Integer;
    Negative: Boolean;
  end;

const
  SignBit = UInt64(1) shl 63;
  FractionMask = UInt64($000FFFFFFFFFFFFF);

function BitLength(Value: UInt64): Integer;
{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
asm
  .NOFRAME
  BSR RAX, RCX
  JZ @Zero
  INC EAX
  RET
@Zero:
  XOR EAX, EAX
end;
{$ELSE}
const
  NibbleBits: array[0..15] of Byte = (0, 1, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 4, 4, 4, 4);
begin
  var Word := Cardinal(Value shr 32);
  if Word <> 0 then
    Result := 32
  else
  begin
    Result := 0;
    Word := Cardinal(Value);
  end;
  if Word >= $10000 then
  begin
    Inc(Result, 16);
    Word := Word shr 16;
  end;
  if Word >= $100 then
  begin
    Inc(Result, 8);
    Word := Word shr 8;
  end;
  if Word >= $10 then
  begin
    Inc(Result, 4);
    Word := Word shr 4;
  end;
  Inc(Result, NibbleBits[Word]);
end;
{$ENDIF}

function ShiftLeft(const A: TWide; Count: Integer): TWide;
begin
  if Count = 0 then
    Exit(A);
  if Count < 64 then
  begin
    Result.Hi := (A.Hi shl Count) or (A.Lo shr (64 - Count));
    Result.Lo := A.Lo shl Count;
  end
  else
  begin
    Result.Hi := A.Lo shl (Count - 64);
    Result.Lo := 0;
  end;
end;

function ShiftRightSticky(const A: TWide; Count: Integer): TWide;
begin
  if Count = 0 then
    Exit(A);
  Result.Hi := 0;
  if Count < 64 then
  begin
    Result.Hi := A.Hi shr Count;
    Result.Lo := (A.Hi shl (64 - Count)) or (A.Lo shr Count) or
      UInt64(Ord(A.Lo shl (64 - Count) <> 0));
  end
  else if Count = 64 then
    Result.Lo := A.Hi or UInt64(Ord(A.Lo <> 0))
  else if Count < 128 then
  begin
    Dec(Count, 64);
    Result.Lo := (A.Hi shr Count) or UInt64(Ord((A.Hi shl (64 - Count) <> 0) or (A.Lo <> 0)));
  end
  else
    Result.Lo := UInt64(Ord((A.Hi or A.Lo) <> 0));
end;

function IsZero(const A: TWide): Boolean; inline;
begin
  Result := (A.Lo or A.Hi) = 0;
end;

procedure Normalize(var A: TTerm);
begin
  var Length := BitLength(A.Magnitude.Hi);
  if Length = 0 then
    Length := BitLength(A.Magnitude.Lo)
  else
    Inc(Length, 64);
  if Length = 0 then
    Exit;
  if Length = 128 then
    A.Magnitude := ShiftRightSticky(A.Magnitude, 1)
  else
    A.Magnitude := ShiftLeft(A.Magnitude, 127 - Length);
  Inc(A.Scale, Length - 127);
end;

function Decode(Bits: UInt64; RoundMultiplier: Boolean): TTerm;
begin
  Result.Negative := Bits and SignBit <> 0;
  var Exponent := Integer(Bits shr 52 and $7FF);
  var Mantissa := Bits and FractionMask;
  if Exponent = 0 then
    Exponent := 1
  else
    Mantissa := Mantissa or (UInt64(1) shl 52);

  // The Gekko single-precision multiplier has 25 significant bits and
  // rounds halfway cases up. Its exponent can grow past binary64.
  if RoundMultiplier then
  begin
    var Dropped := BitLength(Mantissa) - 25;
    if Dropped > 0 then
    begin
      var UnitBit := UInt64(1) shl Dropped;
      Mantissa := (Mantissa + (UnitBit shr 1)) and not (UnitBit - 1);
    end;
  end;
  Result.Scale := Exponent - (1023 + 52);
  Result.Magnitude.Lo := Mantissa;
  Result.Magnitude.Hi := 0;
end;

function Multiply(A, B: UInt64): TWide;
begin
  var LowA := UInt64(Cardinal(A));
  var LowB := UInt64(Cardinal(B));
  var LowProduct := LowA * LowB;
  var Cross := LowA * (B shr 32) + (A shr 32) * LowB + (LowProduct shr 32);
  Result.Lo := (Cross shl 32) or Cardinal(LowProduct);
  Result.Hi := (A shr 32) * (B shr 32) + (Cross shr 32);
end;

function RoundTerm(A: TTerm; SinglePrecision: Boolean; Mode: Cardinal; out Inexact, RoundedUp: Boolean): UInt64;
begin
  var Fraction := 52;
  var Bias := 1023;
  var Sign := A.Negative;
  var SignEncoding := UInt64(Ord(Sign)) shl 63;
  if SinglePrecision then
  begin
    Fraction := 23;
    Bias := 127;
    SignEncoding := UInt64(Ord(Sign)) shl 31;
  end;
  Result := SignEncoding;
  Inexact := False;
  RoundedUp := False;
  if IsZero(A.Magnitude) then
    Exit;
  var Exponent := A.Scale + 126;
  var MinExponent := 1 - Bias;
  if (Mode and 4 <> 0) and (Exponent < MinExponent) then
  begin
    Inexact := True;
    Exit;
  end;
  var Discard := 126 - Fraction;
  if Exponent < MinExponent then
  begin
    Inc(Discard, MinExponent - Exponent);
    Exponent := MinExponent;
  end;
  var Bits := ShiftRightSticky(A.Magnitude, Discard - 2).Lo;
  var Mantissa := Bits shr 2;
  var Lost := Bits and 3;
  Inexact := Lost <> 0;
  case Mode and 3 of
    0:
      RoundedUp := (Lost > 2) or ((Lost = 2) and Odd(Mantissa));
    1:
      RoundedUp := False;
    2:
      RoundedUp := Inexact and not Sign;
    3:
      RoundedUp := Inexact and Sign;
  end;
  Inc(Mantissa, Ord(RoundedUp));
  var HiddenBit := UInt64(1) shl Fraction;
  if Mantissa = HiddenBit * 2 then
  begin
    Mantissa := HiddenBit;
    Inc(Exponent);
  end;
  if Exponent > Bias then
  begin
    var Infinity := UInt64(2 * Bias + 1) shl Fraction;
    RoundedUp := ((Mode and 3) = 0) or (((Mode and 3) = 2) and not Sign) or
      (((Mode and 3) = 3) and Sign);
    Inexact := True;
    Exit(SignEncoding or (Infinity - UInt64(Ord(not RoundedUp))));
  end;
  if Mantissa >= HiddenBit then
    Result := SignEncoding or (UInt64(Exponent + Bias) shl Fraction);
  Result := Result or (Mantissa and (HiddenBit - 1));
end;

function GekkoFusedFinite(A, B, C: UInt64; SinglePrecision, MultiplyOnly: Boolean; Mode: Cardinal; out Inexact, RoundedUp: Boolean): UInt64;
begin
  var Product := Decode(A, False);
  var Multiplier := Decode(C, SinglePrecision);
  Product.Magnitude := Multiply(Product.Magnitude.Lo, Multiplier.Magnitude.Lo);
  Product.Negative := Product.Negative xor Multiplier.Negative;
  Inc(Product.Scale, Multiplier.Scale);
  Normalize(Product);
  if not MultiplyOnly then
  begin
    var Addend := Decode(B, False);
    Normalize(Addend);
    if IsZero(Product.Magnitude) then
    begin
      if IsZero(Addend.Magnitude) and (Addend.Negative <> Product.Negative) then
        Addend.Negative := Mode and 3 = 3;
      Product := Addend;
    end
    else if not IsZero(Addend.Magnitude) then
    begin
      if Product.Scale < Addend.Scale then
      begin
        var Temp := Product;
        Product := Addend;
        Addend := Temp;
      end;
      var Small := ShiftRightSticky(Addend.Magnitude, Product.Scale - Addend.Scale);
      var Large := Product.Magnitude;
      if Product.Negative = Addend.Negative then
      begin
        Product.Magnitude.Lo := Large.Lo + Small.Lo;
        Product.Magnitude.Hi := Large.Hi + Small.Hi + UInt64(Ord(Product.Magnitude.Lo < Large.Lo));
      end
      else
      begin
        if (Large.Hi < Small.Hi) or ((Large.Hi = Small.Hi) and (Large.Lo < Small.Lo)) then
        begin
          Product.Negative := Addend.Negative;
          var Temp := Large;
          Large := Small;
          Small := Temp;
        end;
        Product.Magnitude.Lo := Large.Lo - Small.Lo;
        Product.Magnitude.Hi := Large.Hi - Small.Hi - UInt64(Ord(Large.Lo < Small.Lo));
        if IsZero(Product.Magnitude) then
          Product.Negative := Mode and 3 = 3;
      end;
      Normalize(Product);
    end;
  end;
  Result := RoundTerm(Product, SinglePrecision, Mode, Inexact, RoundedUp);
end;

function GekkoRoundSingle(Bits: UInt64; Mode: Cardinal; out Inexact, RoundedUp: Boolean): Cardinal;
begin
  var Term := Decode(Bits, False);
  Normalize(Term);
  Result := Cardinal(RoundTerm(Term, True, Mode, Inexact, RoundedUp));
end;

function DivideWithSticky(Remainder, Divisor: UInt64): UInt64;
{$IF Defined(CPUX64) and Defined(MSWINDOWS)}
asm
  .NOFRAME
  TEST RDX, RDX
  JZ @Zero
  // Normalized dividend is below twice the divisor. The scaled
  // quotient fits in 55 bits and a nonzero remainder sets the sticky bit.
  MOV R8, RDX
  MOV RDX, RCX
  MOV RAX, RCX
  SHR RDX, 10
  SHL RAX, 54
  DIV R8
  TEST RDX, RDX
  JZ @Done
  OR RAX, 1
@Done:
  RET
@Zero:
  MOV RAX, $007FFFFFFFFFFFFF
end;
{$ELSE}
begin
  var Quotient: UInt64 := 0;
  for var Bit := 54 downto 0 do
  begin
    if Remainder >= Divisor then
    begin
      Quotient := Quotient or (UInt64(1) shl Bit);
      Dec(Remainder, Divisor);
    end;
    Remainder := Remainder shl 1;
  end;
  Result := Quotient or UInt64(Ord(Remainder <> 0));
end;
{$ENDIF}

function GekkoDivideFinite(A, B: UInt64; Mode: Cardinal): UInt64;
begin
  var Numerator := Decode(A, False);
  var Denominator := Decode(B, False);
  Numerator.Negative := Numerator.Negative xor Denominator.Negative;
  if Numerator.Magnitude.Lo = 0 then
    Exit(UInt64(Ord(Numerator.Negative)) shl 63);
  var AShift := 53 - BitLength(Numerator.Magnitude.Lo);
  var BShift := 53 - BitLength(Denominator.Magnitude.Lo);
  var Remainder := Numerator.Magnitude.Lo shl AShift;
  var Divisor := Denominator.Magnitude.Lo shl BShift;
  Numerator.Scale := Numerator.Scale - AShift - Denominator.Scale + BShift - 54;
  if Remainder < Divisor then
  begin
    Remainder := Remainder shl 1;
    Dec(Numerator.Scale);
  end;

  // Keep the 53-bit quotient, its halfway bit and the sticky remainder.
  Numerator.Magnitude.Lo := DivideWithSticky(Remainder, Divisor);
  Normalize(Numerator);
  var Inexact, RoundedUp: Boolean;
  Result := RoundTerm(Numerator, False, Mode, Inexact, RoundedUp);
end;

end.

