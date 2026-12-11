{$I GCWideArithmetic.pasm}


function PacketArea(A, B, C: Integer2): TGeometryArea;
begin
  Result := DepthSubtract(
    WideMultiply(WideSigned(C.X - A.X), WideSigned(B.Y - A.Y)),
    WideMultiply(WideSigned(C.Y - A.Y), WideSigned(B.X - A.X)));
end;

function PacketAreaSign(Area: TGeometryArea): Integer;
begin
  Result := if Integer(Area.Y) < 0 then -1 else if (Area.X or Area.Y) = 0 then 0 else 1;
end;

function PacketAreaMagnitude(Area: TGeometryArea): TGeometryArea;
begin
  Result := WideAbs(Area);
end;

procedure StorePair(Offset: Integer; Value: Cardinal2);
begin
  OutputWords[Offset] := Integer(Value.X);
  OutputWords[Offset + 1] := Integer(Value.Y);
end;

procedure StoreInverseArea(Offset: Integer; Area: TGeometryArea);
begin
  StorePair(Offset, EncodeSingleAsWide(1.0 / WideUnsignedFloat(Area)));
end;

function StoreEdge(Offset: Integer; A, B: Integer2; Sign: Integer): TGeometryArea;
begin
  var DX := (B.X - A.X) * Sign;
  var DY := (B.Y - A.Y) * Sign;
  var Origin := DepthSubtract(WideMultiply(WideSigned(DX), WideSigned(A.Y - 9)),
    WideMultiply(WideSigned(DY), WideSigned(A.X - 9)));
  OutputWords[Offset] := Integer(Origin.X);
  OutputWords[Offset + 1] := DY * 16;
  OutputWords[Offset + 2] := -DX * 16;
  OutputWords[Offset + 3] := if (DY > 0) or ((DY = 0) and (DX < 0)) then 0 else 1;
  Result := DepthAdd(WideAbs(Origin), DepthAdd(
    DepthScale(WideAbs(WideSigned(DY)), Cardinal((ScreenWidth + 1) * 16)),
    DepthScale(WideAbs(WideSigned(DX)), Cardinal((ScreenHeight + 1) * 16))));
end;

function FixedDepthValue(Value: Single): Cardinal2;
begin
  Result := Cardinal2(Cardinal(Abs(Value)), 0);
  if Value < 0.0 then
    Result := DepthSubtract(Cardinal2(0), Result);
end;

procedure StoreDepthPlane(Offset: Integer; A, B, C: Single; Area, BoundB, BoundC: TGeometryArea; Enabled: Boolean);
begin
  StorePair(Offset + 36, Cardinal2(0));
  if (not Enabled) or ((A = B) and (A = C)) then
    Exit;
  var Bound := WideUnsignedFloat(Area) + WideUnsignedFloat(BoundB) + WideUnsignedFloat(BoundC);
  var MaxDepth := Max(1.0, Max(Abs(A), Max(Abs(B), Abs(C))));
  var Magnitude := MaxDepth * 2.0;
  var Scale := Cardinal(256);
  while (Scale > 0) and ((MaxDepth * Single(Scale) >= 4294967296.0) or
    (Magnitude * Single(Scale) * Bound >= 9.22336E18)) do
    Scale := Scale shr 1;
  if Scale = 0 then
    Exit;
  var FA := A * Single(Scale);
  var FB := B * Single(Scale);
  var FC := C * Single(Scale);
  if (FA <> Trunc(FA)) or (FB <> Trunc(FB)) or (FC <> Trunc(FC)) then
    Exit;
  var Origin := FixedDepthValue(FA);
  StorePair(Offset + 30, WideMultiply(Origin, Area));
  StorePair(Offset + 32, DepthSubtract(FixedDepthValue(FB), Origin));
  StorePair(Offset + 34, DepthSubtract(FixedDepthValue(FC), Origin));
  StorePair(Offset + 36, DepthScale(Area, Scale));
end;
