var
  [Binding(0, 0), ReadOnly] Scanlines: array of Cardinal;
  [Binding(0, 1), ReadOnly] Geometry: array of Cardinal;
  [Binding(0, 2), WriteOnly] OutputPixels: array of Cardinal;
  [PushConstant] Display: record
    Scale, UseGeometry: Cardinal;
  end;

function Mix555(A, B, FA, FB, Shift: Cardinal): Cardinal;
begin
  var R := Min(31, ((A and 31) * FA + (B and 31) * FB) shr Shift);
  var G := Min(31, (((A shr 5) and 31) * FA + ((B shr 5) and 31) * FB) shr Shift);
  var Blue := Min(31, (((A shr 10) and 31) * FA + ((B shr 10) and 31) * FB) shr Shift);
  Result := R or (G shl 5) or (Blue shl 10);
end;

[Vulkan11, LocalSize(16, 8, 1)]
procedure Main;
begin
  var X := GlobalInvocationID.X;
  var Y := GlobalInvocationID.Y;
  var Scale := Display.Scale;
  var Slot := ((Y div Scale) * 256 + X div Scale) * 3;
  var Pair := Scanlines[Slot];
  var Effects := Scanlines[Slot + 1];
  var Layer := Scanlines[Slot + 2];
  var Top := Pair and $7FFF;
  var Below := (Pair shr 16) and $7FFF;
  var Mode := Effects and 7;
  var A := (Effects shr 3) and 63;
  var B := (Effects shr 9) and 63;
  var Bank := Layer shr 18;
  if (Layer <> 0) and (Display.UseGeometry and (Cardinal(1) shl Bank) <> 0) then
  begin
    var U := (Layer and 255) * Scale + X mod Scale;
    var V := (((Layer shr 8) and 255) + Bank * 192) * Scale + Y mod Scale;
    var Fragment := Geometry[V * 256 * Scale + U];
    var Alpha := (Fragment shr 16) and 31;
    if Layer and $10000 <> 0 then
    begin
      if Alpha = 0 then
        Top := Below
      else
        Top := Fragment and $7FFF;
      if Mode = 4 then
        A := Alpha + 1;
    end
    else if Alpha <> 0 then
      Below := Fragment and $7FFF;
  end;
  case Mode of
    1:
      Top := Mix555(Top, Below, A, B, 4);
    2:
      Top := Mix555(Top, $7FFF, 16 - A, A, 4);
    3:
      Top := Mix555(Top, 0, 16 - A, A, 4);
    4:
      Top := Mix555(Top, Below, A, 32 - A, 5);
  end;
  var Master := (Effects shr 16) and 3;
  var Gain := (Effects shr 18) and 31;
  if Master = 1 then
    Top := Mix555(Top, $7FFF, 16 - Gain, Gain, 4)
  else if Master = 2 then
    Top := Mix555(Top, 0, 16 - Gain, Gain, 4);
  var RGB := ((Top and 31) shl 16) or ((Top and $3E0) shl 3) or (Top shr 10);
  OutputPixels[Y * 256 * Scale + X] := $FF000000 or (RGB shl 3) or ((RGB shr 2) and $070707);
end;
