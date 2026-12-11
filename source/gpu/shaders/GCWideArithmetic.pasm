// Low and high words of the signed fixed-point plane, in two's complement.
function DepthAdd(A, B: Cardinal2): Cardinal2;
begin
  var LowWord := A.X + B.X;
  var Carry := if LowWord < A.X then Cardinal(1) else Cardinal(0);
  Result := Cardinal2(LowWord, A.Y + B.Y + Carry);
end;

function DepthSubtract(A, B: Cardinal2): Cardinal2;
begin
  var Borrow := if A.X < B.X then Cardinal(1) else Cardinal(0);
  Result := Cardinal2(A.X - B.X, A.Y - B.Y - Borrow);
end;

function DepthLess(A, B: Cardinal2): Boolean;
begin
  Result := (A.Y < B.Y) or ((A.Y = B.Y) and (A.X < B.X));
end;

function DepthScale(Value: Cardinal2; Factor: Cardinal): Cardinal2;
begin
  var UpperFactor := Factor shr 16;
  var LowerFactor := Factor and $FFFF;
  var UpperValue := Value.X shr 16;
  var LowerValue := Value.X and $FFFF;
  var LowProduct := LowerValue * LowerFactor;
  var Cross1 := UpperValue * LowerFactor + (LowProduct shr 16);
  var Cross2 := LowerValue * UpperFactor + (Cross1 and $FFFF);
  var HighWord := Value.Y * Factor + UpperValue * UpperFactor + (Cross1 shr 16) + (Cross2 shr 16);
  Result := Cardinal2((LowProduct and $FFFF) or (Cross2 shl 16), HighWord);
end;

function DepthQuotient(Numerator, Divisor: Cardinal2; Reciprocal: Single): Cardinal;
begin
  if (Integer(Numerator.Y) < 0) or ((Numerator.Y = 0) and (Numerator.X = 0)) then
    Exit(0);
  // A float estimate seeds the quotient. Both comparisons and the half test use the integer plane.
  var Approximate := (Single(Numerator.Y) * 4294967296.0 + Single(Numerator.X)) * Reciprocal;
  var Whole := Cardinal(Min(Approximate, 16777215.0));
  var Product := DepthScale(Divisor, Whole);
  while DepthLess(Numerator, Product) do
  begin
    Whole := Whole - 1;
    Product := DepthSubtract(Product, Divisor);
  end;
  var Remainder := DepthSubtract(Numerator, Product);
  while (Whole < $FFFFFF) and not DepthLess(Remainder, Divisor) do
  begin
    Remainder := DepthSubtract(Remainder, Divisor);
    Whole := Whole + 1;
  end;
  if Whole = $FFFFFF then
    Exit($FFFFFF);
  var Complement := DepthSubtract(Divisor, Remainder);
  if DepthLess(Complement, Remainder) or
    ((Remainder.X = Complement.X) and (Remainder.Y = Complement.Y) and ((Whole and 1) <> 0)) then
    Whole := Whole + 1;
  Result := Whole;
end;

function WideSigned(Value: Integer): Cardinal2;
begin
  Result := Cardinal2(Cardinal(Value), if Value < 0 then $FFFFFFFF else Cardinal(0));
end;

function WideMultiply(A, B: Cardinal2): Cardinal2;
begin
  Result := DepthScale(A, B.X);
  Result.Y := Result.Y + A.X * B.Y;
end;

function WideAbs(Value: Cardinal2): Cardinal2;
begin
  Result := Value;
  if Integer(Value.Y) < 0 then
    Result := DepthSubtract(Cardinal2(0), Value);
end;

function WideUnsignedFloat(Value: Cardinal2): Single;
begin
  Result := Single(Value.Y) * 4294967296.0 + Single(Value.X);
end;

function EncodeSingleAsWide(Value: Single): Cardinal2;
begin
  var Bits := SingleToBits(Value);
  var Sign := Bits and $80000000;
  var Exponent := Integer(Bits shr 23 and $FF);
  var Fraction := Bits and $7FFFFF;
  if Exponent = 0 then
  begin
    if Fraction = 0 then
      Exit(Cardinal2(0, Sign));
    Exponent := 1;
    while Fraction and $800000 = 0 do
    begin
      Fraction := Fraction shl 1;
      Exponent := Exponent - 1;
    end;
    Fraction := Fraction and $7FFFFF;
  end;
  if Exponent = 255 then
    Exponent := 2047
  else
    Exponent := Exponent + 896;
  Result := Cardinal2(Fraction shl 29, Sign or (Cardinal(Exponent) shl 20) or (Fraction shr 3));
end;

function DecodeWideAsSingle(LowWord, HighWord: Cardinal): Single;
begin
  var Sign := HighWord and $80000000;
  var Exponent := Integer(HighWord shr 20 and $7FF);
  var Fraction := ((HighWord and $FFFFF) shl 3) or (LowWord shr 29);
  var Tail := LowWord and $1FFFFFFF;
  if Exponent >= 1151 then
  begin
    if (Exponent = 2047) and ((Fraction <> 0) or (Tail <> 0)) then
      Exit(BitsToSingle(Sign or $7FC00000));
    Exit(BitsToSingle(Sign or $7F800000));
  end;
  if Exponent < 873 then
    Exit(BitsToSingle(Sign));
  var Bits := Cardinal(0);
  if Exponent >= 897 then
  begin
    Bits := (Cardinal(Exponent - 896) shl 23) or Fraction;
    if (Tail > $10000000) or ((Tail = $10000000) and (Bits and 1 <> 0)) then
      Bits := Bits + 1;
  end
  else
  begin
    var Shift := 897 - Exponent;
    var Mantissa := $800000 or Fraction;
    Bits := Mantissa shr Shift;
    var Half := Cardinal(1) shl (Shift - 1);
    var Remainder := Mantissa and ((Cardinal(1) shl Shift) - 1);
    if (Remainder > Half) or ((Remainder = Half) and ((Tail <> 0) or (Bits and 1 <> 0))) then
      Bits := Bits + 1;
  end;
  Result := BitsToSingle(Sign or Bits);
end;
