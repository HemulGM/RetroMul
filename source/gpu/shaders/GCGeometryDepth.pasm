function GeometryInt64(Index: Integer): Int64;
begin
  Result := Int64(UInt64(Cardinal(TriangleWord(Index))) or
    (UInt64(Cardinal(TriangleWord(Index + 1))) shl 32));
end;


function GeometryInverseArea(Index: Integer): Double;
begin
  Result := BitsToDouble(UInt64(GeometryInt64(Index)));
end;

function GeometryFogCoefficient(Index: Integer): Double;
begin
  Result := BitsToDouble(UInt64(Cardinal(Coordinates[Index])) or (UInt64(Cardinal(Coordinates[Index + 1])) shl 32));
end;

function GeometryExactDepth(Triangle, B, C: Integer; Approximate: Cardinal; Z, V, W: Double;
  Extrapolate: Boolean): Cardinal;
begin
  if (Abs(Z - Double(Approximate)) < 0.499999) and (not Extrapolate or ((Abs(V) <= 1.0) and (Abs(W) <= 1.0))) then
    Exit(Approximate);
  var Divisor := GeometryInt64(Triangle + GeometryDepthOffset + 6);
  if Divisor = Int64(0) then
    Exit(Approximate);
  var Numerator := GeometryInt64(Triangle + GeometryDepthOffset) + Int64(B) * GeometryInt64(Triangle + GeometryDepthOffset + 2) +
    Int64(C) * GeometryInt64(Triangle + GeometryDepthOffset + 4);
  if Numerator <= Int64(0) then
    Exit(0);
  var Integral := Numerator div Divisor;
  var Remainder := Numerator - Integral * Divisor;
  var Complement := Divisor - Remainder;
  if (Remainder > Complement) or ((Remainder = Complement) and ((Integral and Int64(1)) <> Int64(0))) then
    Integral := Integral + Int64(1);
  Result := Cardinal(Min(Integral, Int64(16777215)));
end;
