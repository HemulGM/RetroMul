const
  HeaderWords = 20;
  ClipWords = 30;
  FanSlots = 7;
  ScreenWidth = 640;
  ScreenHeight = 528;

type
  TPacket = record
    Triangles, Stride, RunLength, CoordinateBase, IndexBase: Integer;
    HeaderBase, RegisterBase, VertexBase, ClipBase, XFGroupsEnd, ClipGroupsEnd, DenseIndexBase, ClipFlagWord, DirectIndexBase: Integer;
  end;
  TClipVertex = record
    Position: Single4;
    TexCoords: array[0..7] of Single3;
    Color0, Color1: Cardinal;
  end;
  TPolygon = array[0..9] of TClipVertex;
  TQuad = array[0..3] of TClipVertex;

var
  [Binding(0, 0), ReadOnly] InputWords: array of Integer;
  [Binding(0, 1), ReadOnly] ClipInput: array of Integer;
  [Binding(0, 2), WriteOnly] OutputWords: array of Integer;
  [PushConstant] OutputBase: record WordOffset: Integer; end;

// Batch dispatch bindings.

{$I GCGeometryPacket.pasm}

procedure StoreDenseIndices(Dest, Corner: Integer);
begin
  // Dense index stores.
end;

procedure StoreDirectIndices(Dest, A, B, C: Integer);
begin
  // Direct index stores.
end;

{$I GCGeometryReadVertex.pasm}

procedure ClipPrimitive(PrimitiveIndex, HeaderBase, ClipBase, CoordinateBase, DenseIndexBase, DirectIndexBase, PacketSlot: Integer);
function ReadFloat(Offset: Integer): Single;
begin
  Result := BitsToSingle(Cardinal(InputWords[HeaderBase + Offset]));
end;

function ReadVertex(Index: Integer): TClipVertex;
begin
  Result := ReadClipVertex(Index, ClipBase);
end;

{$I GCGeometryPlanes.pasm}

function ColorCrossing(A, B: Cardinal; Ratio: Double): Cardinal;
begin
  Result := 0;
  for var Channel := 0 to 3 do
  begin
    var Shift := Channel * 8;
    var Start := Integer(A shr Shift and 255);
    var Delta := Integer(B shr Shift and 255) - Start;
    Result := Result or (Cardinal(RoundEven(Double(Start) + Double(Delta) * Ratio)) shl Shift);
  end;
end;

function CrossAxis(A, B: Single; Ratio: Double): Single;
begin
  Result := Single(Double(A) + (Double(B) - Double(A)) * Ratio);
end;

function ClipCrossing(const A, B: TClipVertex; Ratio: Single): TClipVertex;
begin
  Result := Default(TClipVertex);
  var R := Double(Ratio);
  Result.Position := Single4(CrossAxis(A.Position.X, B.Position.X, R), CrossAxis(A.Position.Y, B.Position.Y, R),
    CrossAxis(A.Position.Z, B.Position.Z, R), CrossAxis(A.Position.W, B.Position.W, R));
  Result.Color0 := ColorCrossing(A.Color0, B.Color0, R);
  Result.Color1 := ColorCrossing(A.Color1, B.Color1, R);
  for var Coord := 0 to 7 do
  begin
    var P := A.TexCoords[Coord];
    var Q := B.TexCoords[Coord];
    Result.TexCoords[Coord] := Single3(CrossAxis(P.X, Q.X, R), CrossAxis(P.Y, Q.Y, R), CrossAxis(P.Z, Q.Z, R));
  end;
end;

{$I GCGeometryTriangle.pasm}

function Assemble(Index: Integer): Integer3;
begin
  Result := Integer3(0);
  case InputWords[HeaderBase + 21] of
    $80, $88:
    begin
      var Base := (Index div 2) * 4;
      var Middle := Base + 1 + (Index and 1);
      Result := Integer3(Base, Middle, Middle + 1);
    end;
    $90: Result := Integer3(Index * 3, Index * 3 + 1, Index * 3 + 2);
    $98: Result := Integer3(Index + (Index and 1), Index + 1 - (Index and 1), Index + 2);
    $A0: Result := Integer3(0, Index + 1, Index + 2);
  end;
end;

function EmitClippedTriangle(Index, Offset, Stride: Integer): Integer;
begin
  var Indices := Assemble(Index);
  var A := ReadVertex(Indices.X);
  var B := ReadVertex(Indices.Y);
  var C := ReadVertex(Indices.Z);
  if (A.Position.W = 0.0) or (B.Position.W = 0.0) or (C.Position.W = 0.0) then
    Exit(0);
  var Planes := 0;
  for var Plane := 0 to 5 do
  begin
    var IA := ClipDistance(A.Position, Plane) >= 0.0;
    var IB := ClipDistance(B.Position, Plane) >= 0.0;
    var IC := ClipDistance(C.Position, Plane) >= 0.0;
    if not (IA or IB or IC) then
      Exit(0);
    if not (IA and IB and IC) then
      Planes := Planes or (1 shl Plane);
  end;
  if Planes = 0 then
  begin
    if PositiveW(A.Position) and PositiveW(B.Position) and PositiveW(C.Position) and EmitTriangle(Offset, A, B, C, False) then
      Exit(1);
    Exit(0);
  end;

  var Polygon := Default(TPolygon);
  var Clipped := Default(TPolygon);
  Polygon[0] := A;
  Polygon[1] := B;
  Polygon[2] := C;
  var Count := 3;
  // Re-evaluate each plane after rounding its predecessors' intersections.
  for var Plane := 0 to 5 do
  begin
    var Inside := 0;
    for var Item := 0 to Count - 1 do
      if ClipDistance(Polygon[Item].Position, Plane) >= 0.0 then
        Inside := Inside + 1;
    if Inside = Count then
      Continue;
    if Inside = 0 then
      Exit(0);
    var NewCount := 0;
    var Last := Count - 1;
    var Before := ClipDistance(Polygon[Last].Position, Plane);
    for var Item := 0 to Count - 1 do
    begin
      var After := ClipDistance(Polygon[Item].Position, Plane);
      if ((Before < 0.0) and (After > 0.0)) or ((Before > 0.0) and (After < 0.0)) then
      begin
        if NewCount >= 10 then
          Exit(0);
        var Ratio := Single(Double(Before) / (Double(Before) - Double(After)));
        Clipped[NewCount] := ClipCrossing(Polygon[Last], Polygon[Item], Ratio);
        NewCount := NewCount + 1;
      end;
      if After >= 0.0 then
      begin
        if NewCount >= 10 then
          Exit(0);
        Clipped[NewCount] := Polygon[Item];
        NewCount := NewCount + 1;
      end;
      Last := Item;
      Before := After;
    end;
    Count := NewCount;
    if Count < 3 then
      Exit(0);
    for var Item := 0 to Count - 1 do
      Polygon[Item] := Clipped[Item];
  end;
  if Count > FanSlots + 2 then
    Exit(0);
  for var Item := 0 to Count - 1 do
    if not PositiveW(Polygon[Item].Position) then
      Exit(0);
  Result := 0;
  for var Item := 2 to Count - 1 do
    if EmitTriangle(Offset + Result * Stride, Polygon[0], Polygon[Item - 1], Polygon[Item], False) then
      Result := Result + 1;
end;

function TexelOffset(Index: Integer): Single;
begin
  if Index = 0 then
    Exit(0.0);
  Result := Single(1 shl Min(Index - 1, 4)) * 0.0625;
end;

function EmitLine(Index, Primitive, Offset, Stride: Integer): Integer;
begin
  var First := if Primitive = $A8 then Index * 2 else Index;
  var A := ReadVertex(First);
  var B := ReadVertex(First + 1);
  var Control := InputWords[HeaderBase + 34];
  var Radius := Double(Control and 255) / 12.0d;
  if (A.Position.W = 0.0) or (B.Position.W = 0.0) or (Radius = 0.0d) then
    Exit(0);
  for var Plane := 0 to 5 do
  begin
    var Before := ClipDistance(A.Position, Plane);
    var After := ClipDistance(B.Position, Plane);
    if (Before < 0.0) and (After < 0.0) then
      Exit(0);
    if (Before < 0.0) or (After < 0.0) then
    begin
      var Intersection := ClipCrossing(A, B, Single(Double(Before) / (Double(Before) - Double(After))));
      if Before < 0.0 then
        A := Intersection
      else
        B := Intersection;
    end;
  end;
  if not PositiveW(A.Position) or not PositiveW(B.Position) then
    Exit(0);
  A.Position := Project(A.Position);
  B.Position := Project(B.Position);
  var DX: Single := 0.0;
  var DY: Single := 0.0;
  if Abs(Double(B.Position.X) - Double(A.Position.X)) > Abs(Double(B.Position.Y) - Double(A.Position.Y)) then
    DY := Single(if B.Position.X > A.Position.X then Radius else -Radius)
  else
    DX := Single(if B.Position.Y < A.Position.Y then Radius else -Radius);
  var OppositeA := A;
  var OppositeB := B;
  A.Position.X := A.Position.X - DX;
  A.Position.Y := A.Position.Y - DY;
  B.Position.X := B.Position.X - DX;
  B.Position.Y := B.Position.Y - DY;
  OppositeA.Position.X := OppositeA.Position.X + DX;
  OppositeA.Position.Y := OppositeA.Position.Y + DY;
  OppositeB.Position.X := OppositeB.Position.X + DX;
  OppositeB.Position.Y := OppositeB.Position.Y + DY;
  var Delta := TexelOffset(Control shr 16 and 7);
  for var Coord := 0 to 7 do
    if InputWords[HeaderBase + 35] and (1 shl Coord) <> 0 then
    begin
      OppositeA.TexCoords[Coord].X := OppositeA.TexCoords[Coord].X + Delta;
      OppositeB.TexCoords[Coord].X := OppositeB.TexCoords[Coord].X + Delta;
    end;
  Result := 0;
  if EmitTriangle(Offset, A, B, OppositeB, True) then
    Result := 1;
  if EmitTriangle(Offset + Result * Stride, A, OppositeB, OppositeA, True) then
    Result := Result + 1;
end;

function EmitPoint(Index, Offset, Stride: Integer): Integer;
begin
  var Control := InputWords[HeaderBase + 34];
  var Radius := Double(Control shr 8 and 255) / 12.0d;
  var Vertex := ReadVertex(Index);
  if (Radius = 0.0d) or not PositiveW(Vertex.Position) then
    Exit(0);
  for var Plane := 0 to 5 do
    if ClipDistance(Vertex.Position, Plane) < 0.0 then
      Exit(0);
  Vertex.Position := Project(Vertex.Position);
  var Delta := TexelOffset(Control shr 19 and 7);
  var Corners := Default(TQuad);
  for var Corner := 0 to 3 do
  begin
    var Right := Corner and 1 <> 0;
    var Bottom := Corner and 2 <> 0;
    var V := Vertex;
    V.Position.X := Single(Double(Vertex.Position.X) + (if Right then Radius else -Radius));
    V.Position.Y := Single(Double(Vertex.Position.Y) + (if Bottom then Radius else -Radius));
    for var Coord := 0 to 7 do
      if InputWords[HeaderBase + 36] and (1 shl Coord) <> 0 then
      begin
        if Right then
          V.TexCoords[Coord].X := V.TexCoords[Coord].X + Delta;
        if Bottom then
          V.TexCoords[Coord].Y := V.TexCoords[Coord].Y + Delta;
      end;
    Corners[Corner] := V;
  end;
  Result := 0;
  if EmitTriangle(Offset, Corners[0], Corners[1], Corners[3], True) then
    Result := 1;
  if EmitTriangle(Offset + Result * Stride, Corners[0], Corners[3], Corners[2], True) then
    Result := Result + 1;
end;

begin
  var TriangleCount := InputWords[HeaderBase + 20];
  if PrimitiveIndex >= TriangleCount then
    Exit;
  if DirectIndexBase >= 0 then
  begin
    // Rotate to make the newest vertex supply the exact flat triangle record.
    var Indices := Assemble(PrimitiveIndex);
    var Base := PacketSlot shl 22;
    StoreDirectIndices(DirectIndexBase + PrimitiveIndex * 3, Base + Indices.Z, Base + Indices.X, Base + Indices.Y);
    Exit;
  end;
  if PrimitiveIndex = 0 then
  begin
    // Batched vertex shading uses the packet stride to read only its STQ sets.
    if CoordinateBase <> 0 then
      OutputWords[CoordinateBase] := InputWords[HeaderBase];
    for var WordIndex := 1 to HeaderWords - 1 do
      OutputWords[CoordinateBase + WordIndex] := InputWords[HeaderBase + WordIndex];
  end;
  var Stride := InputWords[HeaderBase];
  var CountStart := CoordinateBase + HeaderWords + TriangleCount * FanSlots * Stride;
  var Offset := CoordinateBase + HeaderWords + PrimitiveIndex * FanSlots * Stride;
  if DenseIndexBase >= 0 then
  begin
    // A run checked against the GX clip planes needs only one record per source triangle.
    Offset := CoordinateBase + HeaderWords + PrimitiveIndex * Stride;
    var Indices := Assemble(PrimitiveIndex);
    var Corner := 0;
    if EmitTriangle(Offset, ReadVertex(Indices.X), ReadVertex(Indices.Y), ReadVertex(Indices.Z), False) then
      Corner := ((PacketSlot shl 22) + Offset) * 3;
    StoreDenseIndices(DenseIndexBase + PrimitiveIndex * 3, Corner);
    Exit;
  end;
  var Primitive := InputWords[HeaderBase + 21];
  var Count := 0;
  case Primitive of
    $A8, $B0: Count := EmitLine(PrimitiveIndex, Primitive, Offset, Stride);
    $B8: Count := EmitPoint(PrimitiveIndex, Offset, Stride);
  else
    Count := EmitClippedTriangle(PrimitiveIndex, Offset, Stride);
  end;
  OutputWords[CountStart + PrimitiveIndex] := Count;
end;

[Vulkan11, LocalSize(32, 1, 1)]
procedure Main;
begin
  // Batch dispatch entry.
  ClipPrimitive(Integer(GlobalInvocationID.X), 0, 0, OutputBase.WordOffset, -1, -1, 0);
end;
