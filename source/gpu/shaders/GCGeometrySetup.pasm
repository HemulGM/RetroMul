const
  HeaderWords = 20;
  VertexStart = 33;
  VertexWords = 30;
  ScreenWidth = 640;
  ScreenHeight = 528;

var
  [Binding(0, 0), ReadOnly] InputWords: array of Integer;
  [Binding(0, 1), WriteOnly] OutputWords: array of Integer;
  [PushConstant] OutputPacket: record BaseWord: Integer; end;

function ReadFloat(Offset: Integer): Single;
begin
  Result := BitsToSingle(Cardinal(InputWords[Offset]));
end;

function Project(Index: Integer): Single4;
begin
  var Offset := VertexStart + Index * VertexWords;
  var W := Single(1.0d / Double(ReadFloat(Offset + 3)));
  var X := Double(ReadFloat(Offset)) * Double(W) * Double(ReadFloat(24)) + Double(ReadFloat(27)) - 342.0d;
  var Y := Double(ReadFloat(Offset + 1)) * Double(W) * Double(ReadFloat(25)) + Double(ReadFloat(28)) - 342.0d;
  var Z := Double(ReadFloat(Offset + 2)) * Double(W) * Double(ReadFloat(26)) + Double(ReadFloat(29));
  Result := Single4(Single(X), Single(Y), Single(Z), W);
end;

{$I GCGeometryPacket.pasm}

[Vulkan11, LocalSize(64, 1, 1)]
procedure Main;
begin
  var Index := Integer(GlobalInvocationID.X);
  if Index >= InputWords[20] then
    Exit;
  if Index = 0 then
    for var WordIndex := 0 to HeaderWords - 1 do
      OutputWords[OutputPacket.BaseWord + WordIndex] := InputWords[WordIndex];
  var IA := 0;
  var IB := 0;
  var IC := 0;
  case InputWords[21] of
    $80, $88:
    begin
      var Base := (Index div 2) * 4;
      IA := Base;
      IB := Base + 1 + (Index and 1);
      IC := IB + 1;
    end;
    $90:
    begin
      IA := Index * 3;
      IB := IA + 1;
      IC := IA + 2;
    end;
    $98:
    begin
      IA := Index + (Index and 1);
      IB := Index + 1 - (Index and 1);
      IC := Index + 2;
    end;
    $A0:
    begin
      IB := Index + 1;
      IC := Index + 2;
    end;
  end;
  var A := Project(IA);
  var B := Project(IB);
  var C := Project(IC);
  var SA := Integer2(Integer(RoundEven(Double(A.X) * 16.0d)), Integer(RoundEven(Double(A.Y) * 16.0d)));
  var SB := Integer2(Integer(RoundEven(Double(B.X) * 16.0d)), Integer(RoundEven(Double(B.Y) * 16.0d)));
  var SC := Integer2(Integer(RoundEven(Double(C.X) * 16.0d)), Integer(RoundEven(Double(C.Y) * 16.0d)));
  var Area := PacketArea(SA, SB, SC);
  var Sign := PacketAreaSign(Area);
  var Offset := OutputPacket.BaseWord + HeaderWords + Index * InputWords[0];
  var Cull := InputWords[22];
  if (Sign = 0) or (Cull = 3) or ((Cull = 1) and (Sign > 0)) or
    ((Cull = 2) and (Sign < 0)) then
  begin
    for var VertexWord := 38 to 43 do
      OutputWords[Offset + VertexWord] := 0;
    Exit;
  end;
  Area := PacketAreaMagnitude(Area);
  var BoundA := StoreEdge(Offset, SB, SC, Sign);
  var BoundB := StoreEdge(Offset + 4, SC, SA, Sign);
  var BoundC := StoreEdge(Offset + 8, SA, SB, Sign);
  var ScissorLT := InputWords[30];
  var ScissorRB := InputWords[31];
  OutputWords[Offset + 12] := Max(ScissorLT and $FFFF, Integer(Floor(Min(A.X, Min(B.X, C.X)))));
  OutputWords[Offset + 13] := Max(ScissorLT shr 16, Integer(Floor(Min(A.Y, Min(B.Y, C.Y)))));
  OutputWords[Offset + 14] := Min(ScissorRB and $FFFF, Integer(Ceil(Max(A.X, Max(B.X, C.X)))));
  OutputWords[Offset + 15] := Min(ScissorRB shr 16, Integer(Ceil(Max(A.Y, Max(B.Y, C.Y)))));
  StoreInverseArea(Offset + 16, Area);
  OutputWords[Offset + 18] := Integer(SingleToBits(A.W));
  OutputWords[Offset + 19] := Integer(SingleToBits(B.W));
  OutputWords[Offset + 20] := Integer(SingleToBits(C.W));
  OutputWords[Offset + 21] := Integer(SingleToBits(A.Z));
  OutputWords[Offset + 22] := Integer(SingleToBits(B.Z));
  OutputWords[Offset + 23] := Integer(SingleToBits(C.Z));
  var VA := VertexStart + IA * VertexWords;
  var VB := VertexStart + IB * VertexWords;
  var VC := VertexStart + IC * VertexWords;
  OutputWords[Offset + 24] := InputWords[VA + 28];
  OutputWords[Offset + 25] := InputWords[VB + 28];
  OutputWords[Offset + 26] := InputWords[VC + 28];
  OutputWords[Offset + 27] := InputWords[VA + 29];
  OutputWords[Offset + 28] := InputWords[VB + 29];
  OutputWords[Offset + 29] := InputWords[VC + 29];
  StoreDepthPlane(Offset, A.Z, B.Z, C.Z, Area, BoundB, BoundC, InputWords[23] <> 0);
  OutputWords[Offset + 38] := SA.X;
  OutputWords[Offset + 39] := SA.Y;
  OutputWords[Offset + 40] := SB.X;
  OutputWords[Offset + 41] := SB.Y;
  OutputWords[Offset + 42] := SC.X;
  OutputWords[Offset + 43] := SC.Y;
  var At := Offset + 44;
  var Mask := InputWords[32];
  for var Coordinate := 0 to 7 do
    if Mask and (1 shl Coordinate) <> 0 then
    begin
      var Source := 4 + Coordinate * 3;
      for var Component := 0 to 2 do
      begin
        OutputWords[At + Component] := InputWords[VA + Source + Component];
        OutputWords[At + Component + 3] := InputWords[VB + Source + Component];
        OutputWords[At + Component + 6] := InputWords[VC + Source + Component];
      end;
      At := At + 9;
    end;
end;
