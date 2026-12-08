const
  HeaderWords = 20;
  FanSlots = 7;
  CommandOffset = 1048576 - 5;

var
  [Binding(0, 0), ReadOnly] InputWords: array of Integer;
  [Binding(0, 1)] OutputWords: array of Integer;

[Vulkan11, LocalSize(1, 1, 1)]
procedure Main;
begin
  var TriangleCount := InputWords[20];
  var Stride := InputWords[0];
  var CountStart := HeaderWords + TriangleCount * FanSlots * Stride;
  var ListStart := CountStart + TriangleCount;
  var Next := ListStart;
  var RecordStart := HeaderWords;
  // Preserve draw and fan order for the fragment shader's ordered EFB writes.
  for var Index := 0 to TriangleCount - 1 do
  begin
    var Count := OutputWords[CountStart + Index];
    for var Fan := 0 to Count - 1 do
    begin
      // A vertex index encodes the triangle record and one of its three corners.
      var Vertex := (RecordStart + Fan * Stride) * 3;
      OutputWords[Next] := Vertex;
      OutputWords[Next + 1] := Vertex + 1;
      OutputWords[Next + 2] := Vertex + 2;
      Next := Next + 3;
    end;
    RecordStart := RecordStart + FanSlots * Stride;
  end;
  OutputWords[0] := -1;
  OutputWords[CommandOffset] := Next - ListStart;
  OutputWords[CommandOffset + 1] := 1;
  OutputWords[CommandOffset + 2] := 0;
  OutputWords[CommandOffset + 3] := 0;
  OutputWords[CommandOffset + 4] := 0;
end;
