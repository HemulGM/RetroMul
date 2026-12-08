[Vulkan11, LocalSize(16, 8, 1)]
procedure Main;
begin
  if ComputeGeometry then
  begin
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
  var Params := ReadPointParams();
  var X := Integer(GlobalInvocationID.X);
  var Y := Integer(GlobalInvocationID.Y);
  if (X < Params.Width) and (Y < Params.Height) then
  begin
    var Span := Draws[PointDrawIndex()].Spans[Y];
    if (X >= Span.First) and (X <= Span.Last) then
    begin
      var Fragment := Span.FragmentOffset + X - Span.First;
      if (Params.ColorMask <> 0) or (Params.StageCount = 0) or (Params.ZTextureControl <> 0) then
        StoreEFB(X + Params.Left, Y + Params.Top, Fragment)
      else
      begin
        var ZTexel: Cardinal;
        WritePointColor(Fragment, Shade(X + Params.Left, Y + Params.Top,
          Fragment * Draws[PointDrawIndex()].FragmentStride, ZTexel));
      end;
    end;
  end;
end;
