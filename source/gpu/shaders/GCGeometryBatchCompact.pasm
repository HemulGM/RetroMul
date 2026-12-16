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

[Vulkan11, LocalSize(32, 1, 1)]
procedure Main;
begin
  var First := Integer(WorkgroupID.X);
  var Lane := Integer(LocalInvocationIndex);
  if (First = 0) and (Lane = 0) then
    Coordinates[0] := -1; // Indexed vertex IDs carry an absolute triangle record.
  var RunLength := Packets[First].RunLength;
  if RunLength = 0 then
    Exit;
  var DirectStart := Packets[First].DirectIndexBase;
  if DirectStart >= 0 then
  begin
    var Inside := IndicesAndCommands[Packets[First].ClipFlagWord] = 0;
    if Lane = 0 then
    begin
      var Command := DirectCommandsBase + First * 5;
      var ExactCommand := CommandsBase + First * 5;
      var Last := First + RunLength - 1;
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
      end;
    end;
    if Inside then
      Exit;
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
      if Packets[Slot].HeaderBase < 0 then
      begin
        // Prepared records already have a fixed output position.
        var Index := Lane;
        while Index < TriangleCount do
        begin
          var Vertex := ((Slot shl 22) + RecordStart + Index * Stride) * 3;
          var Dest := Next + Index * 3;
          IndicesAndCommands[Dest] := Vertex;
          IndicesAndCommands[Dest + 1] := Vertex + 1;
          IndicesAndCommands[Dest + 2] := Vertex + 2;
          Index := Index + 32;
        end;
        Next := Next + TriangleCount * 3;
      end
      else
      begin
        // Clipping produces zero to seven triangles. Prefixes preserve
        // primitive order even when adjacent lanes emit different fan sizes.
        var RecordStep := FanSlots * Stride;
        var CountStart := RecordStart + TriangleCount * RecordStep;
        var Base := 0;
        while Base < TriangleCount do
        begin
          var Index := Base + Lane;
          var Count := 0;
          var Dest := Next;
          // All lanes read the same contiguous count range. No atomics:
          // the offset is independent of workgroup scheduling.
          for var I := 0 to Min(31, TriangleCount - Base - 1) do
          begin
            var Size := Coordinates[CountStart + Base + I];
            if I = Lane then
              Count := Size;
            if I < Lane then
              Dest := Dest + Size * 3;
            Next := Next + Size * 3;
          end;
          for var Fan := 0 to Count - 1 do
          begin
            var Vertex := ((Slot shl 22) + RecordStart + Index * RecordStep + Fan * Stride) * 3;
            IndicesAndCommands[Dest] := Vertex;
            IndicesAndCommands[Dest + 1] := Vertex + 1;
            IndicesAndCommands[Dest + 2] := Vertex + 2;
            Dest := Dest + 3;
          end;
          Base := Base + 32;
        end;
      end;
    end;
  end;
  if Lane <> 0 then
    Exit;
  var Command := CommandsBase + First * 5;
  IndicesAndCommands[Command] := Next - Start;
  IndicesAndCommands[Command + 1] := 1;
  IndicesAndCommands[Command + 2] := Start;
  IndicesAndCommands[Command + 3] := 0;
  IndicesAndCommands[Command + 4] := 0;
end;
