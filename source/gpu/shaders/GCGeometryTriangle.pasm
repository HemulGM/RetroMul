function Project(Position: Single4): Single4;
begin
  var W := Single(1.0d / Double(Position.W));
  var X := Double(Position.X) * Double(W) * Double(ReadFloat(24)) + Double(ReadFloat(27)) - 342.0d;
  var Y := Double(Position.Y) * Double(W) * Double(ReadFloat(25)) + Double(ReadFloat(28)) - 342.0d;
  var Z := Double(Position.Z) * Double(W) * Double(ReadFloat(26)) + Double(ReadFloat(29));
  Result := Single4(Single(X), Single(Y), Single(Z), W);
end;

function EmitProjectedTriangle(Offset: Integer; const VA, VB, VC: TClipVertex;
  const A, B, C: Single4; Cull: Integer): Boolean;
begin
  var SA := Integer2(Integer(RoundEven(Double(A.X) * 16.0d)), Integer(RoundEven(Double(A.Y) * 16.0d)));
  var SB := Integer2(Integer(RoundEven(Double(B.X) * 16.0d)), Integer(RoundEven(Double(B.Y) * 16.0d)));
  var SC := Integer2(Integer(RoundEven(Double(C.X) * 16.0d)), Integer(RoundEven(Double(C.Y) * 16.0d)));
  var Area := Int64(SC.X - SA.X) * Int64(SB.Y - SA.Y) - Int64(SC.Y - SA.Y) * Int64(SB.X - SA.X);
  if (Area = Int64(0)) or (Cull = 3) or ((Cull = 1) and (Area > Int64(0))) or
    ((Cull = 2) and (Area < Int64(0))) then
    Exit(False);
  var Sign := if Area > Int64(0) then 1 else -1;
  Area := Abs(Area);
  var BoundA := StoreEdge(Offset, SB, SC, Sign);
  var BoundB := StoreEdge(Offset + 4, SC, SA, Sign);
  var BoundC := StoreEdge(Offset + 8, SA, SB, Sign);
  var ScissorLT := InputWords[HeaderBase + 30];
  var ScissorRB := InputWords[HeaderBase + 31];
  OutputWords[Offset + 12] := Max(ScissorLT and $FFFF, Integer(Floor(Min(A.X, Min(B.X, C.X)))));
  OutputWords[Offset + 13] := Max(ScissorLT shr 16, Integer(Floor(Min(A.Y, Min(B.Y, C.Y)))));
  OutputWords[Offset + 14] := Min(ScissorRB and $FFFF, Integer(Ceil(Max(A.X, Max(B.X, C.X)))));
  OutputWords[Offset + 15] := Min(ScissorRB shr 16, Integer(Ceil(Max(A.Y, Max(B.Y, C.Y)))));
  Store64(Offset + 16, DoubleToBits(1.0d / Double(Area)));
  OutputWords[Offset + 18] := Integer(SingleToBits(A.W));
  OutputWords[Offset + 19] := Integer(SingleToBits(B.W));
  OutputWords[Offset + 20] := Integer(SingleToBits(C.W));
  OutputWords[Offset + 21] := Integer(SingleToBits(A.Z));
  OutputWords[Offset + 22] := Integer(SingleToBits(B.Z));
  OutputWords[Offset + 23] := Integer(SingleToBits(C.Z));
  OutputWords[Offset + 24] := Integer(VA.Color0);
  OutputWords[Offset + 25] := Integer(VB.Color0);
  OutputWords[Offset + 26] := Integer(VC.Color0);
  OutputWords[Offset + 27] := Integer(VA.Color1);
  OutputWords[Offset + 28] := Integer(VB.Color1);
  OutputWords[Offset + 29] := Integer(VC.Color1);
  StoreDepthPlane(Offset, A.Z, B.Z, C.Z, Area, BoundB, BoundC);
  OutputWords[Offset + 38] := SA.X;
  OutputWords[Offset + 39] := SA.Y;
  OutputWords[Offset + 40] := SB.X;
  OutputWords[Offset + 41] := SB.Y;
  OutputWords[Offset + 42] := SC.X;
  OutputWords[Offset + 43] := SC.Y;
  Result := True;
end;

procedure StoreTriangleTexCoords(Offset: Integer; const VA, VB, VC: TClipVertex);
begin
  var At := Offset + 44;
  var Mask := InputWords[HeaderBase + 32];
  for var Coordinate := 0 to 7 do
    if Mask and (1 shl Coordinate) <> 0 then
    begin
      var STQA := VA.TexCoords[Coordinate];
      var STQB := VB.TexCoords[Coordinate];
      var STQC := VC.TexCoords[Coordinate];
      OutputWords[At] := Integer(SingleToBits(STQA.X));
      OutputWords[At + 1] := Integer(SingleToBits(STQA.Y));
      OutputWords[At + 2] := Integer(SingleToBits(STQA.Z));
      OutputWords[At + 3] := Integer(SingleToBits(STQB.X));
      OutputWords[At + 4] := Integer(SingleToBits(STQB.Y));
      OutputWords[At + 5] := Integer(SingleToBits(STQB.Z));
      OutputWords[At + 6] := Integer(SingleToBits(STQC.X));
      OutputWords[At + 7] := Integer(SingleToBits(STQC.Y));
      OutputWords[At + 8] := Integer(SingleToBits(STQC.Z));
      At := At + 9;
    end;
end;

function EmitTriangle(Offset: Integer; const VA, VB, VC: TClipVertex; Projected: Boolean): Boolean;
begin
  if Projected then
    Result := EmitProjectedTriangle(Offset, VA, VB, VC, VA.Position, VB.Position, VC.Position, 0)
  else
    Result := EmitProjectedTriangle(Offset, VA, VB, VC, Project(VA.Position), Project(VB.Position),
      Project(VC.Position), InputWords[HeaderBase + 22]);
  if Result then
    StoreTriangleTexCoords(Offset, VA, VB, VC);
end;
