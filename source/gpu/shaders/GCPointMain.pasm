[Vulkan11, LocalSize(16, 8, 1)]
procedure Main;
begin
  if ComputeGeometry then
  begin
    var Params := ReadPointParams();
    // Keep a single shading site. Inlining the complete TEV and indirect
    // mip samplers separately for setup and tiled draws is costly on drivers.
    const HeaderWords = 20;
    const FanSlots = 7;
    var Setup := Params.FragmentDepthOffset <> 0;
    var FullXF := Params.FragmentDepthOffset shr 31 <> 0;
    var Slots := if FullXF then FanSlots else 1;
    var First := 0;
    var Limit := Integer(Params.FragmentDepthOffset and $7FFFFFFF);
    var Stride := Coordinates[0];
    var PixelX := Params.Left + Integer(GlobalInvocationID.X);
    var PixelY := Params.Top + Integer(GlobalInvocationID.Y);
    if Setup then
    begin
      if (PixelX >= Params.Left + Params.Width) or (PixelY >= Params.Top + Params.Height) then
        Exit;
    end
    else
    begin
      // Each workgroup owns a disjoint tile, ordered by GX submission.
      var Tile := Coordinates[0] + Integer(WorkgroupID.X) * 3;
      var Position := Coordinates[Tile];
      PixelX := (Position and $FFFF) + Integer(LocalInvocationID.X);
      PixelY := (Position shr 16) + Integer(LocalInvocationID.Y);
      First := Coordinates[Tile + 1];
      Limit := Coordinates[Tile + 2];
    end;
    for var Index := First to Limit - 1 do
    begin
      var Count := 1;
      var RecordStart := 0;
      if Setup then
      begin
        RecordStart := HeaderWords + Index * Slots * Stride;
        if FullXF then
          Count := Coordinates[HeaderWords + Limit * Slots * Stride + Index]
        else if (Coordinates[RecordStart + 38] or Coordinates[RecordStart + 39] or
          Coordinates[RecordStart + 40] or Coordinates[RecordStart + 41] or
          Coordinates[RecordStart + 42] or Coordinates[RecordStart + 43]) = 0 then
          Count := 0;
      end
      else
        RecordStart := Coordinates[Index];
      for var Fan := 0 to Count - 1 do
      begin
        var Triangle := RecordStart + Fan * Stride;
        if GeometryCovers(PixelX, PixelY, Triangle) then
          StoreEFB(PixelX, PixelY, Triangle);
      end;
    end;
    Exit;
  end;
  DrawSpan(Integer(GlobalInvocationID.X), Integer(GlobalInvocationID.Y));
end;
