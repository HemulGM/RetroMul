const
  XFStart = 37;
  RawStart = XFStart + $1100;
  RawWords = 41;
  ClipWords = 30;

type
  TPacket = record
    Triangles, Stride, RunLength, CoordinateBase, IndexBase: Integer;
    HeaderBase, RegisterBase, VertexBase, ClipBase, XFGroupsEnd, ClipGroupsEnd, DenseIndexBase, ClipFlagWord, DirectIndexBase: Integer;
  end;
  TNativeTriangleWords = array[0..55] of Integer;
  TLights = array[0..3] of Single;
  TGeneratedCoords = array[0..7] of Single3;
  TClipVertex = record
    Position: Single4;
    TexCoords: TGeneratedCoords;
    Color0, Color1: Cardinal;
  end;

var
  [Binding(0, 0), ReadOnly] InputWords: array of Integer;
  [Binding(0, 1), WriteOnly] ClipWordsOut: array of Integer;
  // Vertex output bindings.

// Batch dispatch bindings.

// Batch clip planes.

function TransformVertex(VertexIndex, RegisterBase, VertexBase: Integer): TClipVertex;
function RawFloat(Index: Integer): Single;
begin
  Result := BitsToSingle(Cardinal(InputWords[Index]));
end;

function XFIndex(Index: Integer): Cardinal;
begin
  Result := Cardinal(InputWords[RegisterBase + Index]);
end;

function XF(Index: Integer): Single;
begin
  Result := BitsToSingle(XFIndex(Index));
end;

function RawVector(Offset: Integer): Single3;
begin
  Result := Single3(RawFloat(Offset), RawFloat(Offset + 1), RawFloat(Offset + 2));
end;

function XFVector(Offset: Integer): Single3;
begin
  Result := Single3(XF(Offset), XF(Offset + 1), XF(Offset + 2));
end;

function DotSingle(A, B: Single3): Single;
begin
  Result := Single(Double(A.X) * Double(B.X) + Double(A.Y) * Double(B.Y) + Double(A.Z) * Double(B.Z));
end;

function UnitVector(Value: Single3): Single3;
begin
  var Squared := DotSingle(Value, Value);
  Result := Value;
  if Squared > 0.0 then
  begin
    var Scale := 1.0d / Sqrt(Double(Squared));
    Result := Single3(Single(Double(Value.X) * Scale), Single(Double(Value.Y) * Scale), Single(Double(Value.Z) * Scale));
  end;
end;

function TransformRow(Row: Integer; Value: Single3): Single;
begin
  Result := Single(Double(Value.X) * Double(XF(Row)) + Double(Value.Y) * Double(XF(Row + 1)) +
    Double(Value.Z) * Double(XF(Row + 2)) + Double(XF(Row + 3)));
end;

function LightGain(Control: Cardinal; Index: Integer; Position, Normal: Single3): Single;
begin
  var Base := $600 + Index * 16;
  var Diffuse := Control shr 7 and 3;
  var Attenuation := Control shr 9 and 3;
  if ((Attenuation and 1) = 0) and ((Diffuse = 0) or (Diffuse = 3)) then
    Exit(1.0);
  var Direction := XFVector(Base + 10) - Position;
  var DistanceSquared := DotSingle(Direction, Direction);
  if DistanceSquared > 0.0 then
  begin
    var Scale := 1.0d / Sqrt(Double(DistanceSquared));
    Direction := Single3(Single(Double(Direction.X) * Scale), Single(Double(Direction.Y) * Scale),
      Single(Double(Direction.Z) * Scale));
  end;
  if (DistanceSquared = 0.0) and ((Attenuation = 0) or (Attenuation = 2)) then
    Direction := Normal;
  var NormalDot := DotSingle(Normal, Direction);
  Result := 1.0;
  if (Attenuation = 1) or (Attenuation = 3) then
  begin
    var Axis := XFVector(Base + 13);
    var Cosine := XFVector(Base + 4);
    var Distance := XFVector(Base + 7);
    var CosineTerm: Single;
    var DistanceTerm: Single;
    if Attenuation = 3 then
    begin
      CosineTerm := Max(0.0, DotSingle(Direction, Axis));
      DistanceTerm := Single(Double(Distance.X) + Double(Distance.Y) * Sqrt(Double(DistanceSquared)) +
        Double(Distance.Z) * Double(DistanceSquared));
    end
    else
    begin
      CosineTerm := 0.0;
      if NormalDot >= 0.0 then
        CosineTerm := Max(0.0, DotSingle(Normal, Axis));
      if Diffuse <> 0 then
        Distance := UnitVector(Distance);
      DistanceTerm := Single(Double(Distance.X) + Double(CosineTerm) *
        (Double(Distance.Y) + Double(CosineTerm) * Double(Distance.Z)));
    end;
    Result := Single(Max(0.0d, Double(Cosine.X) + Double(CosineTerm) *
      (Double(Cosine.Y) + Double(CosineTerm) * Double(Cosine.Z))));
    if DistanceTerm <> 0.0 then
      Result := Result / DistanceTerm
    else
      Result := if Result > 0.0 then 1.0 else 0.0;
  end;
  case Diffuse of
    1: Result := Result * NormalDot;
    2: Result := Result * Max(0.0, NormalDot);
  end;
end;

function XFColor(Index: Integer): Cardinal;
begin
  var Value := XFIndex(Index);
  Result := (Value shr 8) or (Value shl 24);
end;

function LitColor(Channel: Integer; VertexColor: Cardinal; Position, Normal: Single3): Cardinal;
begin
  Result := 0;
  var RGBControl := XFIndex($100E + Channel);
  var AlphaControl := XFIndex($1010 + Channel);
  // No light or ambient contribution when both channel enables are clear.
  if ((RGBControl or AlphaControl) and 2) = 0 then
  begin
    var ConstantColor := XFColor($100C + Channel);
    var RGB := if RGBControl and 1 <> 0 then VertexColor else ConstantColor;
    var Alpha := if AlphaControl and 1 <> 0 then VertexColor else ConstantColor;
    Exit((RGB and $00FFFFFF) or (Alpha and Cardinal($FF000000)));
  end;
  var Combined := RGBControl = AlphaControl;
  var Portions := if Combined then 1 else 2;
  for var Portion := 0 to Portions - 1 do
  begin
    var Control := if Portion = 0 then RGBControl else AlphaControl;
    var Material := if Control and 1 <> 0 then VertexColor else XFColor($100C + Channel);
    var Bits := if Portion = 0 then Cardinal($00FFFFFF) else Cardinal($FF000000);
    if Control and 2 = 0 then
      Result := Result or (Material and Bits)
    else
    begin
      var Ambient := if Control and $40 <> 0 then VertexColor else XFColor($100A + Channel);
      var First := Portion * 3;
      var Last := if Combined then 3 else 2 + Portion;
      var Lights := Default(TLights);
      for var Component := First to Last do
        Lights[Component] := Single(Ambient shr (Component * 8) and $FF);
      var Mask := (Control shr 2 and $F) or (Control shr 7 and $F0);
      for var Light := 0 to 7 do
        if Mask and (Cardinal(1) shl Light) <> 0 then
        begin
          var Gain := LightGain(Control, Light, Position, Normal);
          var Color := XFColor($603 + Light * 16);
          for var Component := First to Last do
            Lights[Component] := Single(Double(Lights[Component]) +
              Double(Color shr (Component * 8) and $FF) * Double(Gain));
        end;
      for var Component := First to Last do
      begin
        var Intensity := Cardinal(Clamp(Lights[Component], 0.0, 255.0));
        var Value := (Material shr (Component * 8) and $FF) * (Intensity + (Intensity shr 7)) shr 8;
        Result := Result or (Value shl (Component * 8));
      end;
    end;
  end;
end;

function TransformNormal(Base: Integer; Value: Single3): Single3;
begin
  Result := Single3(DotSingle(Value, XFVector(Base)), DotSingle(Value, XFVector(Base + 3)),
    DotSingle(Value, XFVector(Base + 6)));
end;

begin
  Result := Default(TClipVertex);
  var Source := VertexBase + VertexIndex * RawWords;
  var Matrix := InputWords[Source + 38];
  if Matrix < 0 then
    Exit;

  var ObjectPosition := RawVector(Source);
  var M := Matrix * 4;
  var Position := Single3(TransformRow(M, ObjectPosition), TransformRow(M + 4, ObjectPosition),
    TransformRow(M + 8, ObjectPosition));
  var X := Position.X * XF($1020);
  var Y := Position.Y * XF($1022);
  var Z := Single(Double(Position.Z) * Double(XF($1024)) + Double(XF($1025)));
  var W := 1.0;
  if XFIndex($1026) = 0 then
  begin
    W := -Position.Z;
    X := Single(Double(X) + Double(Position.Z) * Double(XF($1021)));
    Y := Single(Double(Y) + Double(Position.Z) * Double(XF($1023)));
  end
  else
  begin
    X := X + XF($1021);
    Y := Y + XF($1023);
  end;
  Result.Position := Single4(X, Y, Z, W);
  var NormalBase := $400 + (Matrix and 31) * 3;
  var Color0 := Cardinal(InputWords[Source + 36]);
  var Color1 := Cardinal(InputWords[Source + 37]);
  var Channels := XFIndex($1009) and 3;
  if Channels <> 0 then
  begin
    var Normal := Single3(0.0, 0.0, 0.0);
    var Controls := XFIndex($100E) or XFIndex($1010);
    if Channels > 1 then
      Controls := Controls or XFIndex($100F) or XFIndex($1011);
    if ((Controls and 2) <> 0) and ((Controls and $783C) <> 0) then
      Normal := UnitVector(TransformNormal(NormalBase, RawVector(Source + 3)));
    Color0 := LitColor(0, Color0, Position, Normal);
    if Channels > 1 then
      Color1 := LitColor(1, Color1, Position, Normal);
  end;
  Result.Color0 := Color0;
  Result.Color1 := Color1;
  var Coords := Default(TGeneratedCoords);
  for var Stage := 0 to Min(8, Integer(XFIndex($103F) and 15)) - 1 do
  begin
    var Spec := XFIndex($1040 + Stage);
    var Row := Integer(Spec shr 7 and 31);
    var Input := Single3(0.0, 0.0, 1.0);
    if Row = 0 then
    begin
      Input.X := ObjectPosition.X;
      Input.Y := ObjectPosition.Y;
      if Spec and 4 <> 0 then
        Input.Z := ObjectPosition.Z;
    end
    else if (Row = 1) or (Row = 3) or (Row = 4) then
    begin
      var Axis := if Row = 1 then 0 else Row - 2;
      var RawNormal := RawVector(Source + 3 + Axis * 3);
      Input.X := RawNormal.X;
      Input.Y := RawNormal.Y;
      if Spec and 4 <> 0 then
        Input.Z := RawNormal.Z;
    end
    else if (Row >= 5) and (Row <= 12) then
    begin
      Input.X := RawFloat(Source + 12 + (Row - 5) * 3);
      Input.Y := RawFloat(Source + 13 + (Row - 5) * 3);
    end;

    case Spec shr 4 and 7 of
      1:
      begin
        var Light := $60A + Integer(Spec shr 15 and 7) * 16;
        var Direction := UnitVector(XFVector(Light) - Position);
        var Previous := Coords[Integer(Spec shr 12 and 7)];
        Coords[Stage] := Single3(Previous.X + DotSingle(Direction, TransformNormal(NormalBase, RawVector(Source + 6))),
          Previous.Y + DotSingle(Direction, TransformNormal(NormalBase, RawVector(Source + 9))), Previous.Z);
      end;
      2, 3:
      begin
        var Color := if (Spec shr 4 and 7) = 2 then Color0 else Color1;
        Coords[Stage] := Single3(Single(Double(Color shr 16 and $FF) / 255.0d),
          Single(Double(Color shr 8 and $FF) / 255.0d), 1.0);
      end;
    else
      var TexMtx := (Cardinal(InputWords[Source + 39 + Stage div 4]) shr ((Stage and 3) * 8) and 63) * 4;
      var STQ := Single3(TransformRow(Integer(TexMtx), Input), TransformRow(Integer(TexMtx) + 4, Input), 1.0);
      if Spec and 2 <> 0 then
        STQ.Z := TransformRow(Integer(TexMtx) + 8, Input);
      if XFIndex($1012) and 1 <> 0 then
      begin
        var Post := XFIndex($1050 + Stage);
        if Post and $100 <> 0 then
        begin
          var NormLength := Sqrt(Double(STQ.X) * Double(STQ.X) + Double(STQ.Y) * Double(STQ.Y) + Double(STQ.Z) * Double(STQ.Z));
          if NormLength > 0.0d then
            STQ := Single3(Single(Double(STQ.X) / NormLength), Single(Double(STQ.Y) / NormLength), Single(Double(STQ.Z) / NormLength));
        end;
        var RowBase := $500 + Integer(Post and 63) * 4;
        STQ := Single3(TransformRow(RowBase, STQ), TransformRow(RowBase + 4, STQ), TransformRow(RowBase + 8, STQ));
      end;
      Coords[Stage] := STQ;
    end;
  end;
  Result.TexCoords := Coords;


end;

// Compute output.
procedure StoreVertex(VertexIndex, HeaderBase, RegisterBase, VertexBase, ClipBase, ClipFlagWord: Integer);
begin
  if VertexIndex >= InputWords[HeaderBase + 33] then
    Exit;
  var Vertex := TransformVertex(VertexIndex, RegisterBase, VertexBase);
  // Batch clip proof.
  var Dest := ClipBase + VertexIndex * ClipWords;
  ClipWordsOut[Dest] := Integer(SingleToBits(Vertex.Position.X));
  ClipWordsOut[Dest + 1] := Integer(SingleToBits(Vertex.Position.Y));
  ClipWordsOut[Dest + 2] := Integer(SingleToBits(Vertex.Position.Z));
  ClipWordsOut[Dest + 3] := Integer(SingleToBits(Vertex.Position.W));
  for var Stage := 0 to 7 do
  begin
    ClipWordsOut[Dest + 4 + Stage * 3] := Integer(SingleToBits(Vertex.TexCoords[Stage].X));
    ClipWordsOut[Dest + 5 + Stage * 3] := Integer(SingleToBits(Vertex.TexCoords[Stage].Y));
    ClipWordsOut[Dest + 6 + Stage * 3] := Integer(SingleToBits(Vertex.TexCoords[Stage].Z));
  end;
  ClipWordsOut[Dest + 28] := Integer(Vertex.Color0);
  ClipWordsOut[Dest + 29] := Integer(Vertex.Color1);
end;

[Vulkan11, LocalSize(64, 1, 1)]
procedure Main;
begin
  // Batch dispatch entry.
  StoreVertex(Integer(GlobalInvocationID.X), 0, XFStart, RawStart, 0, -1);
end;
