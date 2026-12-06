function DepthPlaneInt64(Lo, Hi: Cardinal): Int64;
begin
  Result := Int64(UInt64(Lo) or (UInt64(Hi) shl 32));
end;

function InterpolatePlaneDepth(X, Y: Integer): Cardinal;
begin
  var Params := ReadPointParams();
  var Value := DepthPlaneInt64(Params.OriginLow, Params.OriginHigh) +
    Int64(X) * DepthPlaneInt64(Params.StepXLow, Params.StepXHigh) +
    Int64(Y) * DepthPlaneInt64(Params.StepYLow, Params.StepYHigh);
  if Value <= Int64(0) then
    Exit(0);
  var Numerator := UInt64(Value);
  var Divisor := UInt64(DepthPlaneInt64(Params.DivisorLow, Params.DivisorHigh));
  // The float reciprocal only seeds the quotient. Integer comparisons fix the rounding
  // before the exact half test and avoid division inside the fragment loop.
  var Approximate := Single(Numerator) * BitsToSingle(Params.ReciprocalBits);
  var Whole := UInt64(Cardinal(Min(Approximate, 16777215.0)));
  var Product := Whole * Divisor;
  while Product > Numerator do
  begin
    Whole := Whole - UInt64(1);
    Product := Product - Divisor;
  end;
  var Remainder := Numerator - Product;
  while (Remainder >= Divisor) and (Whole < UInt64($FFFFFF)) do
  begin
    Remainder := Remainder - Divisor;
    Whole := Whole + UInt64(1);
  end;
  if Whole = UInt64($FFFFFF) then
    Exit($FFFFFF);
  // Match Gekko raster depth rounding at an exact half, including tie-to-even.
  var Complement := Divisor - Remainder;
  if (Remainder > Complement) or ((Remainder = Complement) and ((Whole and UInt64(1)) <> UInt64(0))) then
    Whole := Whole + UInt64(1);
  if Whole >= UInt64($FFFFFF) then
    Exit($FFFFFF);
  Result := Cardinal(Whole);
end;
