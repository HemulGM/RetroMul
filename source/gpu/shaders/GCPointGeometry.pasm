function GeometryEdge(X, Y, Edge: Integer): Integer;
begin
  Result := TriangleWord(Edge) + X * TriangleWord(Edge + 1) + Y * TriangleWord(Edge + 2);
end;

function GeometryCovers(X, Y, Triangle: Integer): Boolean;
begin
  if (X < TriangleWord(Triangle + GeometryBoundsOffset)) or (Y < TriangleWord(Triangle + GeometryBoundsOffset + 1)) or
    (X > TriangleWord(Triangle + GeometryBoundsOffset + 2)) or (Y > TriangleWord(Triangle + GeometryBoundsOffset + 3)) then
    Exit(False);
  Result := (GeometryEdge(X, Y, Triangle) >= TriangleWord(Triangle + 3)) and
    (GeometryEdge(X, Y, Triangle + GeometryEdgeWords) >= TriangleWord(Triangle + 7)) and
    (GeometryEdge(X, Y, Triangle + 2 * GeometryEdgeWords) >= TriangleWord(Triangle + 11));
end;

function GeometryInt64(Index: Integer): Int64;
begin
  Result := Int64(UInt64(Cardinal(TriangleWord(Index))) or
    (UInt64(Cardinal(TriangleWord(Index + 1))) shl 32));
end;

function GeometrySingle(Index: Integer): Single;
begin
  Result := BitsToSingle(Cardinal(TriangleWord(Index)));
end;

function GeometryTextureWeights(X, Y, Triangle: Integer): TGeometryWeights;
begin
  var InvArea := BitsToDouble(UInt64(GeometryInt64(Triangle + GeometryInvAreaOffset)));
  Result := Default(TGeometryWeights);
  Result.X := Double(GeometryEdge(X, Y, Triangle)) * InvArea * Double(GeometrySingle(Triangle + GeometryWeightOffset));
  Result.Y := Double(GeometryEdge(X, Y, Triangle + GeometryEdgeWords)) * InvArea * Double(GeometrySingle(Triangle + GeometryWeightOffset + 1));
  Result.Z := Double(GeometryEdge(X, Y, Triangle + 2 * GeometryEdgeWords)) * InvArea * Double(GeometrySingle(Triangle + GeometryWeightOffset + 2));
end;

procedure GeometrySTQ(Triangle, Coordinate: Integer; Weights: TGeometryWeights; out S, T, Q: Double);
begin
  var PA := Weights.X;
  var PB := Weights.Y;
  var PC := Weights.Z;
  var Coord := Triangle + GeometryTexCoordOffset + Coordinate * 9;
  Q := PA * Double(GeometrySingle(Coord + 2)) + PB * Double(GeometrySingle(Coord + 5)) +
    PC * Double(GeometrySingle(Coord + 8));
  if Q = 0.0 then
    Q := 1.0;
  S := PA * Double(GeometrySingle(Coord)) + PB * Double(GeometrySingle(Coord + 3)) +
    PC * Double(GeometrySingle(Coord + 6));
  T := PA * Double(GeometrySingle(Coord + 1)) + PB * Double(GeometrySingle(Coord + 4)) +
    PC * Double(GeometrySingle(Coord + 7));
end;

function GeometryProjectUV(Triangle, Coordinate: Integer; Weights: TGeometryWeights): Single2;
begin
  var S: Double;
  var T: Double;
  var Q: Double;
  GeometrySTQ(Triangle, Coordinate, Weights, S, T, Q);
  Result := Single2(Single(S / Q), Single(T / Q));
end;

function GeometryUVWeighted(Stage: TPointStage; Triangle: Integer; Weights: TGeometryWeights): Integer2;
begin
  if ComputeInterpolatedGeometry then
  begin
    var Coordinate := Stage.OriginS and 7;
    var S: Double;
    var T: Double;
    var Q: Double;
    GeometrySTQ(Triangle, Coordinate, Weights, S, T, Q);
    var STQ := GeometryNativeSTQ(Coordinate);
    var Reciprocal := if STQ.Z = 0.0 then 1.0 else 1.0 / STQ.Z;
    Exit(Integer2(GeometryRoundUV(S, Q, STQ.X * Reciprocal, Stage.StepS),
      GeometryRoundUV(T, Q, STQ.Y * Reciprocal, Stage.StepT)));
  end;
  Result := GeometryScaleUV(Stage, GeometryProjectUV(Triangle, Stage.OriginS and 7, Weights));
end;

function GeometryUV(Stage: TPointStage; X, Y, Triangle: Integer): Integer2;
begin
  var UV := GeometryProjectUV(Triangle, Stage.OriginS and 7, GeometryTextureWeights(X, Y, Triangle));
  Result := GeometryScaleUV(Stage, UV);
end;

function GeometryColorComponent(A, B, C: Cardinal; Shift: Integer; U, V, W: Double; Candidate: Single): Cardinal;
begin
  var Value := Double(A shr Shift and 255) * U + Double(B shr Shift and 255) * V +
    Double(C shr Shift and 255) * W;
  Result := GeometryRoundColor(Value, Candidate) shl Shift;
end;

function GeometryColor(X, Y, Triangle, Channel: Integer): Cardinal;
begin
  var Base := Triangle + GeometryColorOffset + Channel * 3;
  var A := Cardinal(TriangleWord(Base));
  var B := Cardinal(TriangleWord(Base + 1));
  var C := Cardinal(TriangleWord(Base + 2));
  if (A = B) and (A = C) then
    Exit(A);
  var InvArea := BitsToDouble(UInt64(GeometryInt64(Triangle + GeometryInvAreaOffset)));
  var U := Double(Single(Double(GeometryEdge(X, Y, Triangle)) * InvArea));
  var V := Double(Single(Double(GeometryEdge(X, Y, Triangle + GeometryEdgeWords)) * InvArea));
  var W := Double(Single(Double(GeometryEdge(X, Y, Triangle + 2 * GeometryEdgeWords)) * InvArea));
  var Native := GeometryNativeColor(Channel);
  Result := GeometryColorComponent(A, B, C, 0, U, V, W, Native.X) or
    GeometryColorComponent(A, B, C, 8, U, V, W, Native.Y) or
    GeometryColorComponent(A, B, C, 16, U, V, W, Native.Z) or
    GeometryColorComponent(A, B, C, 24, U, V, W, Native.W);
end;

function GeometryDepthSample(X, Y, Triangle: Integer; Center, Extrapolate: Boolean): Cardinal;
begin
  var B := GeometryEdge(X, Y, Triangle + GeometryEdgeWords);
  var C := GeometryEdge(X, Y, Triangle + 2 * GeometryEdgeWords);
  if Center then
  begin
    B := B + (TriangleWord(Triangle + 5) div 2) + (TriangleWord(Triangle + 6) div 2);
    C := C + (TriangleWord(Triangle + 9) div 2) + (TriangleWord(Triangle + 10) div 2);
  end;
  var InvArea := BitsToDouble(UInt64(GeometryInt64(Triangle + GeometryInvAreaOffset)));
  var A := Double(GeometrySingle(Triangle + GeometryZOffset));
  var V := Double(B) * InvArea;
  var W := Double(C) * InvArea;
  var Z := Clamp(A + V * (Double(GeometrySingle(Triangle + GeometryZOffset + 1)) - A) +
    W * (Double(GeometrySingle(Triangle + GeometryZOffset + 2)) - A), 0.0, 16777215.0);
  Result := Cardinal(RoundEven(Z));
  if (Abs(Z - Double(Result)) < 0.499999) and (not Extrapolate or ((Abs(V) <= 1.0) and (Abs(W) <= 1.0))) then
    Exit;
  var Divisor := GeometryInt64(Triangle + GeometryDepthOffset + 6);
  if Divisor = Int64(0) then
    Exit;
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
function GeometryDepth(X, Y, Triangle: Integer): Cardinal;
begin
  Result := GeometryDepthSample(X, Y, Triangle, False, False);
end;

function GeometryProjectiveAxis(Coord, Component, X, Y, Triangle: Integer;
  BX, CX, BY, CY: Double; out Origin, StepX, StepY: Double): Double;
begin
  Origin := Double(GeometrySingle(Coord + Component)) * Double(GeometrySingle(Triangle + GeometryWeightOffset));
  var B := Double(GeometrySingle(Coord + Component + 3)) * Double(GeometrySingle(Triangle + GeometryWeightOffset + 1)) - Origin;
  var C := Double(GeometrySingle(Coord + Component + 6)) * Double(GeometrySingle(Triangle + GeometryWeightOffset + 2)) - Origin;
  StepX := B * BX + C * CX;
  StepY := B * BY + C * CY;
  Result := Origin + (Double(X) + Double(GeometrySampleCenter - TriangleWord(Triangle + GeometryVertexOffset)) * 0.0625) * StepX +
    (Double(Y) + Double(GeometrySampleCenter - TriangleWord(Triangle + GeometryVertexOffset + 1)) * 0.0625) * StepY;
end;

function GeometryReciprocal(Q: Double): Double;
begin
  Result := if Q = 0.0 then 1.0 else 1.0 / Q;
end;

function GeometryLODEntry(Stage: TPointStage; Footprint: Single): Cardinal;
begin
  var Bias := Integer(Stage.WrapModes shr 24 and 127);
  if Bias >= 64 then
    Bias := Bias - 128;
  var LOD := Integer((SingleToBits(Footprint) and $7FFFFFFF) shr 19) - 2032 + Bias;
  var FilterFlag := if LOD > 0 then GeometryMinLinear else LinearFilter;
  Result := if Stage.Flags and FilterFlag <> 0 then FilterLinear else 0;
  var Last := Integer(Stage.WrapModes shr 4 and 15);
  if Last = 0 then
    Exit;
  var Upper := Integer(Stage.WrapModes shr 16 and 255);
  var Lower := Integer(Stage.WrapModes shr 8 and 255);
  if LOD > Upper then
    LOD := Upper
  else if LOD < Lower then
    LOD := Lower;
  if Stage.Flags and GeometryNearestMip <> 0 then
    LOD := LOD + 8;
  var Level := Min(Last, LOD shr 4);
  Result := Result or Cardinal(Level);
  if (Stage.Flags and GeometryNearestMip = 0) and (Level < Last) then
    Result := Result or (Cardinal(LOD and 15) shl 4);
end;

function GeometryFilter(Stage: TPointStage; X, Y, Triangle: Integer): Cardinal;
begin
  var Coord := Triangle + GeometryTexCoordOffset + (Stage.OriginS and 7) * 9;
  var InvArea := BitsToDouble(UInt64(GeometryInt64(Triangle + GeometryInvAreaOffset)));
  var BX := Double(TriangleWord(Triangle + 5)) * InvArea;
  var CX := Double(TriangleWord(Triangle + 9)) * InvArea;
  var BY := Double(TriangleWord(Triangle + 6)) * InvArea;
  var CY := Double(TriangleWord(Triangle + 10)) * InvArea;
  X := X and not 1;
  Y := Y and not 1;
  var Q0: Double;
  var QX: Double;
  var QY: Double;
  var Origin: Double;
  var SX: Double;
  var SY: Double;
  var TX: Double;
  var TY: Double;
  var Q := GeometryProjectiveAxis(Coord, 2, X, Y, Triangle, BX, CX, BY, CY, Q0, QX, QY);
  var S := GeometryProjectiveAxis(Coord, 0, X, Y, Triangle, BX, CX, BY, CY, Origin, SX, SY);
  var T := GeometryProjectiveAxis(Coord, 1, X, Y, Triangle, BX, CX, BY, CY, Origin, TX, TY);
  if (QX = 0.0) and (QY = 0.0) then
  begin
    var Scale := GeometryReciprocal(Q0);
    SX := SX * Scale;
    SY := SY * Scale;
    TX := TX * Scale;
    TY := TY * Scale;
  end
  else
  begin
    var Base := GeometryReciprocal(Q);
    var NextX := GeometryReciprocal(Q + QX);
    var NextY := GeometryReciprocal(Q + QY);
    SX := (S + SX) * NextX - S * Base;
    SY := (S + SY) * NextY - S * Base;
    TX := (T + TX) * NextX - T * Base;
    TY := (T + TY) * NextY - T * Base;
  end;
  if Stage.WrapModes and $80000000 <> 0 then
  begin
    S := Abs(SX) + Abs(SY);
    T := Abs(TX) + Abs(TY);
  end
  else
  begin
    S := Max(Abs(SX), Abs(SY));
    T := Max(Abs(TX), Abs(TY));
  end;
  var ScaleS := Double(Stage.StepS);
  var ScaleT := Double(Stage.StepT);
  if ComputeIndirect then
  begin
    ScaleS := ScaleS / Double(1 shl (Stage.OriginS shr 8 and 15));
    ScaleT := ScaleT / Double(1 shl (Stage.OriginS shr 12 and 15));
  end;
  Result := GeometryLODEntry(Stage, Single(Max(S * ScaleS, T * ScaleT)));
end;

function GeometryFogExp(Value: Double): Double;
begin
  // Range reduction keeps the series within [-ln(2), 0]. Square three times to undo it.
  Value := Value * 0.125;
  var Power: Double := 1.0;
  for var Index := 0 to 15 do
    Power := 1.0 + Value * Power / Double(16 - Index);
  Power := Power * Power;
  Power := Power * Power;
  Result := Power * Power;
end;

function GeometryFogWeight(Depth: Cardinal; SampleX: Integer): Cardinal;
begin
  var Header := PointCoordinateBase();
  var Mode := Coordinates[Header + 1];
  var Scale := BitsToDouble(UInt64(Cardinal(Coordinates[Header + 4])) or (UInt64(Cardinal(Coordinates[Header + 5])) shl 32));
  var Offset := BitsToDouble(UInt64(Cardinal(Coordinates[Header + 6])) or (UInt64(Cardinal(Coordinates[Header + 7])) shl 32));
  var EyeZ: Double := 0.0;
  if Mode and 8 <> 0 then
    EyeZ := Scale * (Double(Depth) * 0.000000059604644775390625)
  else
  begin
    var Denominator := Coordinates[Header + 2] - Integer(Depth shr Coordinates[Header + 3]);
    if Denominator <> 0 then
      EyeZ := Scale / Double(Denominator)
    else if Scale <> 0.0 then
      EyeZ := if Scale < 0.0 then -1.0E100d else 1.0E100d;
  end;
  if Mode and 16 <> 0 then
  begin
    var Distance := Min(Abs(SampleX - Coordinates[Header + 8] * 16), 5120);
    var Index := Min(Distance div 512, 9);
    var Fraction := Distance - Index * 512;
    var Adjustment := Coordinates[Header + 9 + Index] * (512 - Fraction) + Coordinates[Header + 10 + Index] * Fraction;
    EyeZ := EyeZ * (Double(Adjustment) * 0.00000762939453125);
  end;
  var Density := Clamp(EyeZ - Offset, 0.0, 1.0);
  case Mode and 7 of
    4: Density := 1.0 - GeometryFogExp((-5.5451774444795625d) * Density);
    5: Density := 1.0 - GeometryFogExp((-5.5451774444795625d) * (Density * Density));
    6: Density := GeometryFogExp((-5.5451774444795625d) * (1.0 - Density));
    7:
    begin
      Density := 1.0 - Density;
      Density := GeometryFogExp((-5.5451774444795625d) * (Density * Density));
    end;
  end;
  Result := Cardinal(RoundEven(Density * 256.0));
end;

