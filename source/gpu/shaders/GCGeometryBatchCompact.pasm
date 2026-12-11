const
  HeaderWords = 20;
  FanSlots = 7;
  ArenaWords = 4 * 1048576;
  PacketCapacity = ((2147483647 div 3) + 1) div ArenaWords;
  CommandsBase = (ArenaWords div 44) * 3;
  DirectCommandsBase = CommandsBase + PacketCapacity * 6;

type
  TPacket = record
    Triangles, Stride, RunLength, CoordinateBase, IndexBase: Integer;
    HeaderBase, RegisterBase, VertexBase, ClipBase, XFGroupsEnd, ClipGroupsEnd, DenseIndexBase, ClipFlagWord, DirectIndexBase: Integer;
  end;

var
  [Binding(0, 0)] Coordinates: array of Integer;
  [Binding(0, 1)] IndicesAndCommands: array of Integer;
  [Binding(0, 2), ReadOnly] Packets: array of TPacket;

[Vulkan11, LocalSize(1, 1, 1)]
procedure Main;
begin
  var First := Integer(GlobalInvocationID.X);
  if First = 0 then
    Coordinates[0] := -1; // Indexed vertex IDs carry an absolute triangle record.
  var RunLength := Packets[First].RunLength;
  if RunLength = 0 then
    Exit;
  var DirectStart := Packets[First].DirectIndexBase;
  if DirectStart >= 0 then
  begin
    var Command := DirectCommandsBase + First * 5;
    var ExactCommand := CommandsBase + First * 5;
    var Last := First + RunLength - 1;
    var Inside := IndicesAndCommands[Packets[First].ClipFlagWord] = 0;
    IndicesAndCommands[Command] :=
      if Inside then Packets[Last].DirectIndexBase + 3 * Packets[Last].Triangles - DirectStart else 0;
    IndicesAndCommands[Command + 1] := 1;
    IndicesAndCommands[Command + 2] := DirectStart;
    IndicesAndCommands[Command + 3] := 0;
    IndicesAndCommands[Command + 4] := 0;
    if Inside then
    begin
      IndicesAndCommands[ExactCommand] := 0;
      IndicesAndCommands[ExactCommand + 1] := 1;
      IndicesAndCommands[ExactCommand + 2] := Packets[First].IndexBase;
      IndicesAndCommands[ExactCommand + 3] := 0;
      IndicesAndCommands[ExactCommand + 4] := 0;
      Exit;
    end;
  end;
  var Start := Packets[First].IndexBase;
  var Next := Start;
  var Dense := False;
  if Packets[First].ClipFlagWord >= 0 then
    Dense := IndicesAndCommands[Packets[First].ClipFlagWord] = 0;
  if Dense then
  begin
    var Last := First + RunLength - 1;
    Next := Packets[Last].DenseIndexBase + 3 * Packets[Last].Triangles;
  end
  else
  begin
    for var Slot := First to First + RunLength - 1 do
    begin
      var RecordStart := Packets[Slot].CoordinateBase + HeaderWords;
      var TriangleCount := Packets[Slot].Triangles;
      var Stride := Packets[Slot].Stride;
      var Prepared := Packets[Slot].HeaderBase < 0;
      var RecordStep := Stride;
      if not Prepared then
        RecordStep := FanSlots * Stride;
      var CountStart := RecordStart + TriangleCount * RecordStep;
      for var Index := 0 to TriangleCount - 1 do
      begin
        var Count := 1;
        if not Prepared then
          Count := Coordinates[CountStart + Index];
        for var Fan := 0 to Count - 1 do
        begin
          var Vertex := ((Slot shl 22) + RecordStart + Fan * Stride) * 3;
          IndicesAndCommands[Next] := Vertex;
          IndicesAndCommands[Next + 1] := Vertex + 1;
          IndicesAndCommands[Next + 2] := Vertex + 2;
          Next := Next + 3;
        end;
        RecordStart := RecordStart + RecordStep;
      end;
    end;
  end;
  var Command := CommandsBase + First * 5;
  IndicesAndCommands[Command] := Next - Start;
  IndicesAndCommands[Command + 1] := 1;
  IndicesAndCommands[Command + 2] := Start;
  IndicesAndCommands[Command + 3] := 0;
  IndicesAndCommands[Command + 4] := 0;
end;
