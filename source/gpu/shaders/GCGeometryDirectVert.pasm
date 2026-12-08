{$I GCGeometryDirectInput.pasm}

// The index generator rotates each triangle to put its newest vertex first.
// That vertex supplies the exact flat edge and interpolation record.
function TriangleSiblings(Index, Primitive: Integer): Integer2;
begin
  case Primitive of
    $80, $88:
      if Index and 3 >= 2 then
        Exit(Integer2(Index and not 3, Index - 1));
    $90:
      if Index mod 3 = 2 then
        Exit(Integer2(Index - 2, Index - 1));
    $98:
      if Index >= 2 then
        Exit(Integer2(Index - 2 + (Index and 1), Index - 1 - (Index and 1)));
    $A0:
      if Index >= 2 then
        Exit(Integer2(0, Index - 1));
  end;
  Result := Integer2(-1, -1);
end;

[Vertex, Vulkan11]
procedure Main;
const
  ScreenWidth = 640;
  ScreenHeight = 528;
var
  OutputWords: TNativeTriangleWords;
  HeaderBase: Integer;

function ReadFloat(Offset: Integer): Single;
begin
  Result := BitsToSingle(Cardinal(InputWords[HeaderBase + Offset]));
end;

{$I GCGeometryPacket.pasm}
{$I GCGeometryTriangle.pasm}

begin
  var Slot := NativeIndex shr 22;
  var VertexIndex := NativeIndex and $3FFFFF;
  var Offsets := $1100 + Slot * 3;
  HeaderBase := InputWords[Offsets];
  var VertexDataBase := InputWords[Offsets + 1];
  var VertexBase := InputWords[Offsets + 2];
  HardwareTriangle := Slot shl 22;
  var Vertex := ReadDirectVertex(VertexIndex, VertexDataBase, VertexBase);
  var Screen := Project(Vertex.Position);
  {$I GCGeometryDirectInterpolants.pasm}
  var X := Integer(RoundEven(Double(Screen.X) * 16.0d)) - 1;
  var Y := Integer(RoundEven(Double(Screen.Y) * 16.0d)) - 1;
  NativePosition := Single4(Single(X) * 0.0001220703125 - 1.0,
    Single(Y) * 0.0001220703125 - 1.0, 0.0, 1.0);

  PacketValid := 0;
  OutputWords := Default(TNativeTriangleWords);
  var Siblings := TriangleSiblings(VertexIndex, InputWords[HeaderBase + 21]);
  if Siblings.X >= 0 then
  begin
    var A := ReadDirectVertex(Siblings.X, VertexDataBase, VertexBase);
    var B := ReadDirectVertex(Siblings.Y, VertexDataBase, VertexBase);
    if EmitProjectedTriangle(0, A, B, Vertex, Project(A.Position), Project(B.Position), Screen,
      InputWords[HeaderBase + 22]) then
    begin
      PacketValid := 1;
      {$I GCGeometryDirectTexCoords.pasm}
    end;
  end;
  {$I GCGeometryDirectVaryings.pasm}
end;
