function PacketArea(A, B, C: Integer2): TGeometryArea;
begin
  Result := Int64(C.X - A.X) * Int64(B.Y - A.Y) - Int64(C.Y - A.Y) * Int64(B.X - A.X);
end;

function PacketAreaSign(Area: TGeometryArea): Integer;
begin
  Result := if Area > Int64(0) then 1 else if Area < Int64(0) then -1 else 0;
end;

function PacketAreaMagnitude(Area: TGeometryArea): TGeometryArea;
begin
  Result := Abs(Area);
end;

procedure Store64(Offset: Integer; Value: UInt64);
begin
  OutputWords[Offset] := Integer(Cardinal(Value));
  OutputWords[Offset + 1] := Integer(Cardinal(Value shr 32));
end;

procedure StoreInverseArea(Offset: Integer; Area: TGeometryArea);
begin
  Store64(Offset, DoubleToBits(1.0d / Double(Area)));
end;

function StoreEdge(Offset: Integer; A, B: Integer2; Sign: Integer): TGeometryArea;
begin
  var DX := Int64(B.X - A.X) * Int64(Sign);
  var DY := Int64(B.Y - A.Y) * Int64(Sign);
  var Origin := DX * Int64(A.Y - 9) - DY * Int64(A.X - 9);
  OutputWords[Offset] := Integer(Origin);
  OutputWords[Offset + 1] := Integer(DY) * 16;
  OutputWords[Offset + 2] := -Integer(DX) * 16;
  OutputWords[Offset + 3] := if (DY > Int64(0)) or ((DY = Int64(0)) and (DX < Int64(0))) then 0 else 1;
  Result := Abs(Origin) + Abs(DY) * Int64((ScreenWidth + 1) * 16) + Abs(DX) * Int64((ScreenHeight + 1) * 16);
end;

procedure StoreDepthPlane(Offset: Integer; A, B, C: Single; Area, BoundB, BoundC: TGeometryArea; Enabled: Boolean);
begin
  Store64(Offset + 36, UInt64(0));
  if not Enabled then
    Exit;
  var Origin := Double(A);
  var StepB := Double(B) - Origin;
  var StepC := Double(C) - Origin;
  if (StepB = 0.0d) and (StepC = 0.0d) then
    Exit;
  var Magnitude := Max(1.0d, Max(Abs(Origin), Max(Abs(StepB), Abs(StepC))));
  var Budget := Int64($7FFFFFFFFFFFFFFF) div (Area + BoundB + BoundC);
  if (Magnitude > 2147483647.0d) or not (Magnitude < Double(Budget)) then
    Exit;
  var Scale := Int64(256);
  while Magnitude * Double(Scale) >= Double(Budget) do
    Scale := Scale shr 1;
  Origin := Origin * Double(Scale);
  StepB := StepB * Double(Scale);
  StepC := StepC * Double(Scale);
  var FixedOrigin := Int64(Origin);
  var FixedStepB := Int64(StepB);
  var FixedStepC := Int64(StepC);
  if (Double(FixedOrigin) <> Origin) or (Double(FixedStepB) <> StepB) or (Double(FixedStepC) <> StepC) then
    Exit;
  Store64(Offset + 30, UInt64(FixedOrigin * Area));
  Store64(Offset + 32, UInt64(FixedStepB));
  Store64(Offset + 34, UInt64(FixedStepC));
  Store64(Offset + 36, UInt64(Area * Scale));
end;

