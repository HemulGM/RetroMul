var
  [Binding(0, 3), ReadOnly] Coordinates: array of Integer;
  [Input, Builtin(VertexIndex)] Index: Integer;
  [Output, Builtin(Position)] Position: Single4;
  [Output, Location(0), Flat] Triangle: Integer;

[Vertex, Vulkan11]
procedure Main;
begin
  // Word 0 gives the record stride. Twenty words of draw state precede the triangles.
  var Stride := Coordinates[0];
  if (Stride < 0) and (Index = 0) then
  begin
    // Dense draws share one degenerate vertex for discarded or zero-area triangles.
    Triangle := 0;
    Position := Single4(0.0, 0.0, 0.0, 1.0);
    Exit;
  end;
  var RecordStart := 20 + (Index div 3) * Stride;
  if Stride < 0 then
    RecordStart := Index div 3;
  Triangle := RecordStart;
  // Indexed batches keep the packet number above the 22-bit arena address.
  var Vertex := (RecordStart and $3FFFFF) + 38 + (Index mod 3) * 2;
  var X := Coordinates[Vertex] - 1;
  var Y := Coordinates[Vertex + 1] - 1;
  Position := Single4(Single(X) * 0.0001220703125 - 1.0,
    Single(Y) * 0.0001220703125 - 1.0, 0.0, 1.0);
end;
