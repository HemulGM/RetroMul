var
  [Binding(0, 0), ReadOnly]
  PackedTexels: array of Cardinal;
  [Binding(0, 1), WriteOnly]
  Texels: array of Cardinal;
  [PushConstant]
  Params: record
    WordCount, TilesPerRow, Format: Cardinal;
  end;

function Expand5(Value: Cardinal): Cardinal;
begin
  Result := (Value shl 3) or (Value shr 2);
end;

function Decode16(Value, Format: Cardinal): Cardinal;
var
  R, G, B, A: Cardinal;
begin
  // Each pair of source bytes is big-endian in MEM1.
  Value := ((Value and $FF) shl 8) or ((Value shr 8) and $FF);
  if Format = 3 then
    Result := ((Value shr 8) shl 24) or (Value and $FF) * $010101
  else
  begin
    A := 255;
    if Format = 4 then
    begin
      R := Expand5(Value shr 11);
      G := (Value shr 5) and 63;
      G := (G shl 2) or (G shr 4);
      B := Expand5(Value and 31);
    end
    else if Value and $8000 <> 0 then
    begin
      R := Expand5((Value shr 10) and 31);
      G := Expand5((Value shr 5) and 31);
      B := Expand5(Value and 31);
    end
    else
    begin
      A := ((Value shr 12) and 7) * 255 div 7;
      R := ((Value shr 8) and 15) * 17;
      G := ((Value shr 4) and 15) * 17;
      B := (Value and 15) * 17;
    end;
    Result := (A shl 24) or (R shl 16) or (G shl 8) or B;
  end;
end;

[Vulkan11, LocalSize(64, 1, 1)]
procedure Main;
var
  Index, Tile, TileX, TileY, Position, X, Destination, Value, Intensity: Cardinal;
begin
  Index := GlobalInvocationID.X;
  if Index < Params.WordCount then
  begin
    Value := PackedTexels[Index];
    Tile := Index shr 3;
    TileX := Tile mod Params.TilesPerRow;
    TileY := Tile div Params.TilesPerRow;
    Position := Index and 7;
    if Params.Format = 1 then
    begin
      Destination := ((TileY * 8 + Position) * Params.TilesPerRow + TileX) * 8;
      for X := 0 to 7 do
      begin
        // The first texel is the high nibble of each source byte.
        Intensity := Value shr ((X xor 1) * 4) and 15;
        Texels[Destination + X] := Intensity * $11111111;
      end;
    end
    else if Params.Format = 2 then
    begin
      Destination := ((TileY * 4 + (Position shr 1)) * Params.TilesPerRow + TileX) * 8 + (Position and 1) * 4;
      for X := 0 to 3 do
      begin
        Intensity := Value shr (X * 8) and $FF;
        Texels[Destination + X] := Intensity * $01010101;
      end;
    end
    else
    begin
      Destination := ((TileY * 4 + (Position shr 1)) * Params.TilesPerRow + TileX) * 4 + (Position and 1) * 2;
      Texels[Destination] := Decode16(Value and $FFFF, Params.Format);
      Texels[Destination + 1] := Decode16(Value shr 16, Params.Format);
    end;
  end;
end;
