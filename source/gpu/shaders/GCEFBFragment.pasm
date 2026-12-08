[Fragment, Vulkan11]
procedure Main;
begin
  var X := Integer(FragmentPosition.X);
  var Y := Integer(FragmentPosition.Y);
  var Triangle := HardwareTriangle;
  if ComputeRasterBatch then
    Triangle := Triangle and $3FFFFF;
  if not GeometryCovers(X, Y, Triangle) then
    Discard;
  var Params := ReadPointParams();
  var Texel: Cardinal;
  var Color := Shade(X, Y, Triangle, Texel);
  if not PassesAlphaTest(Color shr 24, Params.AlphaTest) then
    Discard;
  if ComputeGeometryFog then
  begin
    var Weight := GeometryQuadFog(X, Y, Triangle);
    if Weight <> 0 then
      Color := BlendFog(Color, Params.FogColor, Weight);
  end;
  if Params.DestAlpha and $100 <> 0 then
    Color := (Color and $FFFFFF) or ((Params.DestAlpha and $FF) shl 24);
  if (Params.PixelFormat = 1) and (Params.BlendMode and 4 <> 0) then
  begin
    var Threshold := ((X xor Y) and 1) * 2 + (Y and 1);
    Color := Color - (Color shr 6 and $030303) + Cardinal(Threshold) * $010101;
  end;
  Color := PackEFBColor(Color, Params.PixelFormat);
  // Preserve the exact layout of the packed color plane.
  AttachmentColor := Cardinal4(Color and $FF, Color shr 8 and $FF, Color shr 16 and $FF, 1);
  // A monotonic, one-to-one encoding of all 24-bit depths as normal D32 floats.
  AttachmentDepth := 0.0;
  if Params.DepthMode and 1 <> 0 then
  begin
    var Depth: Cardinal;
    if ComputeGeometryZ and (Params.ZTextureControl <> 0) and (Params.EarlyDepth = 0) then
      Depth := GeometryTexturedDepth(X, Y, Triangle, Texel, Params.ZTextureControl, Params.ZTextureBias)
    else
      Depth := GeometryDepth(X, Y, Triangle);
    AttachmentDepth := BitsToSingle($3E800000 + Depth);
  end;
end;
