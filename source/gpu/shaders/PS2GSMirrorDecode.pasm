{$I PS2GSLLETables.pasm}
type
  TPush = record
    BP, BW, Format, X0, Y0, W, H, PaletteAt, TA0, TA1, AEM, NarrowPalette: Cardinal;
  end;
var
  [Binding(0, 0), ReadOnly]
  RAM: array of Cardinal;
  [Binding(0, 1), WriteOnly]
  Pixels: array of Cardinal;
  [Binding(0, 2), ReadOnly]
  Colors: array of Cardinal;
  [PushConstant]
  PC: TPush;
{$I PS2GSAddress.pasm}

[Vulkan11, LocalSize(8, 8, 1)]
procedure Main;
begin
  var Q := GlobalInvocationID.XY;
  // A full PSMT8 chain shares one palette. Rows are stacked for dispatch,
  // but each level is tightly packed in the transfer buffer.
  var Levels := PC.Format shr 8;
  if Levels > 1 then
  begin
    var Y := Q.Y;
    var W := PC.W;
    var H := PC.H;
    var Level := Cardinal(0);
    var Base := Cardinal(0);
    while Y >= H do
    begin
      Y := Y - H;
      Base := Base + W * H;
      W := W shr 1;
      H := H shr 1;
      Level := Level + 1;
      if Level >= Levels then
        Exit;
    end;
    if Q.X >= W then
      Exit;
    var Source := Colors[PC.PaletteAt + 256 + Level];
    var Index := RawTexel(Source and $3FFF, Source shr 16, Q.X, Y, $13);
    Pixels[Base + Y * W + Q.X] := Colors[PC.PaletteAt + Index];
    Exit;
  end;
  if (Q.X >= PC.W) or (Q.Y >= PC.H) then
    Exit;
  var V := RawTexel(PC.BP, PC.BW, Q.X + PC.X0, Q.Y + PC.Y0, PC.Format);
  if (PC.Format = 2) or (PC.Format = 10) or (PC.Format = $32) or (PC.Format = $3A) then
  begin
    var Alpha :=
      if (V and $8000) <> 0 then
        PC.TA1
      else
        (if (PC.AEM <> 0) and ((V and $7FFF) = 0) then Cardinal(0)
      else
        PC.TA0);
    V := ((V and 31) shl 3) or (((V shr 5) and 31) shl 11) or (((V shr 10) and 31) shl 19) or (Alpha shl 24);
  end
  else if (PC.Format = 1) or (PC.Format = $31) then
  begin
    V := V and $FFFFFF;
    if (V <> 0) or (PC.AEM = 0) then
      V := V or (PC.TA0 shl 24);
  end
  else if (PC.Format = $13) or (PC.Format = $14) or (PC.Format = $1B) or (PC.Format = $24) or (PC.Format = $2C) then
  begin
    if PC.NarrowPalette = 0 then
      V := Colors[PC.PaletteAt + V]
    else
    begin
      var Pair := Colors[PC.PaletteAt + (V shr 1)];
      V := (Pair shr ((V and 1) * 16)) and $FFFF;
      var Alpha := if (V and $8000) <> 0 then PC.TA1
        else (if (PC.AEM <> 0) and (V = 0) then Cardinal(0) else PC.TA0);
      V := ((V and 31) shl 3) or (((V shr 5) and 31) shl 11) or (((V shr 10) and 31) shl 19) or (Alpha shl 24);
    end;
  end;
  Pixels[Q.Y * PC.W + Q.X] := V;
end;
