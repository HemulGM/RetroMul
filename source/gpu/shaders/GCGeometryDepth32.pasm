function GeometryReadWide(Index: Integer): Cardinal2;
begin
  Result := Cardinal2(Cardinal(TriangleWord(Index)), Cardinal(TriangleWord(Index + 1)));
end;

function GeometryInverseArea(Index: Integer): Single;
begin
  var Words := GeometryReadWide(Index);
  Result := DecodeWideAsSingle(Words.X, Words.Y);
end;

function GeometryFogCoefficient(Index: Integer): Single;
begin
  Result := DecodeWideAsSingle(Cardinal(Coordinates[Index]), Cardinal(Coordinates[Index + 1]));
end;

function GeometryExactDepth(Triangle, B, C: Integer; Approximate: Cardinal; Z, V, W: Single;
  Extrapolate: Boolean): Cardinal;
begin
  var Index := Triangle + GeometryDepthOffset;
  var Divisor := GeometryReadWide(Index + 6);
  if (Divisor.X or Divisor.Y) = 0 then
    Exit(Approximate);
  var Numerator := DepthAdd(GeometryReadWide(Index), DepthAdd(
    WideMultiply(WideSigned(B), GeometryReadWide(Index + 2)),
    WideMultiply(WideSigned(C), GeometryReadWide(Index + 4))));
  Result := DepthQuotient(Numerator, Divisor, 1.0 / WideUnsignedFloat(Divisor));
end;
