[Vulkan11, LocalSize(16, 8, 1)]
procedure Main;
begin
  if ComputeGeometry then
  begin
    var Params := ReadPointParams();
    if Params.FragmentDepthOffset <> 0 then
    begin
      // Setup and XF write triangle records directly. Each tile walks them
      // in submission order, as it does for a CPU-generated tile list.
      const HeaderWords = 20;
      const FanSlots = 7;
      var SetupX := Params.Left + Integer(GlobalInvocationID.X);
      var SetupY := Params.Top + Integer(GlobalInvocationID.Y);
      if (SetupX >= Params.Left + Params.Width) or (SetupY >= Params.Top + Params.Height) then
        Exit;
      var FullXF := Params.FragmentDepthOffset shr 31 <> 0;
      var Primitives := Integer(Params.FragmentDepthOffset and $7FFFFFFF);
      var Stride := Coordinates[0];
      var Slots := if FullXF then FanSlots else 1;
      var CountStart := HeaderWords + Primitives * Slots * Stride;
      for var Primitive := 0 to Primitives - 1 do
      begin
        var RecordStart := HeaderWords + Primitive * Slots * Stride;
        var Count := 0;
        if FullXF then
          Count := Coordinates[CountStart + Primitive]
        else
          if (Coordinates[RecordStart + 38] or Coordinates[RecordStart + 39] or
            Coordinates[RecordStart + 40] or Coordinates[RecordStart + 41] or
            Coordinates[RecordStart + 42] or Coordinates[RecordStart + 43]) <> 0 then
            Count := 1;
        for var Fan := 0 to Count - 1 do
        begin
          var Triangle := RecordStart + Fan * Stride;
          if GeometryCovers(SetupX, SetupY, Triangle) then
            StoreEFB(SetupX, SetupY, Triangle);
        end;
      end;
      Exit;
    end;
    // Each workgroup owns a disjoint tile. Every pixel sees triangles in GX submission order.
    var Tile := Coordinates[0] + Integer(WorkgroupID.X) * 3;
    var Position := Coordinates[Tile];
    var PixelX := (Position and $FFFF) + Integer(LocalInvocationID.X);
    var PixelY := (Position shr 16) + Integer(LocalInvocationID.Y);
    for var Index := Coordinates[Tile + 1] to Coordinates[Tile + 2] - 1 do
    begin
      var Triangle := Coordinates[Index];
      if GeometryCovers(PixelX, PixelY, Triangle) then
        StoreEFB(PixelX, PixelY, Triangle);
    end;
    Exit;
  end;
  DrawSpan(Integer(GlobalInvocationID.X), Integer(GlobalInvocationID.Y));
end;
