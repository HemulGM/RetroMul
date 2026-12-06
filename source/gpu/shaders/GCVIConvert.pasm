var
  [Binding(0, 0), ReadOnly]
  XFB: array of Cardinal;
  [Binding(0, 1), WriteOnly]
  Pixels: array of Cardinal;

  [PushConstant]
  Layout: record
    Top, Bottom, Stride, XOffset, Width, Height, Interlaced: Cardinal;
  end;

function Channel(Value: Integer): Cardinal;
begin
  Result := Cardinal(Clamp(Value, 0, 65535)) shr 8;
end;

[Vulkan11, LocalSize(16, 8, 1)]
procedure Main;
begin
  var X := GlobalInvocationID.X;
  var Y := GlobalInvocationID.Y;
  if (X >= Layout.Width) or (Y >= Layout.Height) then
    Exit;
  var Offset := Layout.Top + Y * Layout.Stride;
  if Layout.Interlaced <> 0 then
  begin
    Offset := (Y shr 1) * Layout.Stride;
    if Y and 1 <> 0 then
      Offset := Offset + Layout.Bottom
    else
      Offset := Offset + Layout.Top;
  end;
  var Pixel := X + Layout.XOffset;
  var Address := Offset + (Pixel and not Cardinal(1)) * 2;
  var WordIndex := Address shr 2;
  var Shift := (Address and 3) * 8;
  var PackedPair := XFB[WordIndex] shr Shift;
  if Shift <> 0 then
    PackedPair := PackedPair or (XFB[WordIndex + 1] shl (32 - Shift));
  var Luma := (Integer(PackedPair shr ((Pixel and 1) * 16) and $FF) - 16) * 298 + 128;
  var U := Integer(PackedPair shr 8 and $FF) - 128;
  var V := Integer(PackedPair shr 24) - 128;
  Pixels[Y * Layout.Width + X] := $FF000000 or (Channel(Luma + 409 * V) shl 16) or
    (Channel(Luma - 100 * U - 208 * V) shl 8) or Channel(Luma + 516 * U);
end;
