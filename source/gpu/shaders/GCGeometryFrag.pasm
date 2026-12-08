[Fragment, Vulkan11, EarlyFragmentTests, PixelInterlockOrdered]
procedure Main;
begin
  var X := Integer(FragmentPosition.X);
  var Y := Integer(FragmentPosition.Y);
  var Triangle := HardwareTriangle;
  if ComputeRasterBatch then
    Triangle := Triangle and $3FFFFF;
  Interlock begin
    // Keep GX edge rules at subpixel ties. The rasterizer generates the fragment candidates.
    if GeometryCovers(X, Y, Triangle) then
      StoreEFB(X, Y, Triangle);
  end;
end;
