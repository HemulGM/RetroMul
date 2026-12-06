var
  [Binding(0, 0), ReadOnly]
  Blocks: array of Cardinal;
  [Binding(0, 1), WriteOnly]
  Texels: array of Cardinal;
  [PushConstant]
  Params: record
    BlockCount, TilesPerRow: Cardinal;
  end;

function Expand565(Color: Cardinal): Cardinal;
var
  Red, Green, Blue: Cardinal;
begin
  Red := Color shr 11 and 31;
  Green := Color shr 5 and 63;
  Blue := Color and 31;
  Result := $FF000000 or (Red shl 19) or (Red shr 2 shl 16) or
    (Green shl 10) or (Green shr 4 shl 8) or (Blue shl 3) or (Blue shr 2);
end;

function BlendCMPR(A, B: Cardinal): Cardinal;
var
  RB, G: Cardinal;
begin
  RB := ((5 * (A and $00FF00FF) + 3 * (B and $00FF00FF)) shr 3) and $00FF00FF;
  G := ((5 * (A and $0000FF00) + 3 * (B and $0000FF00)) shr 3) and $0000FF00;
  Result := $FF000000 or RB or G;
end;

[Vulkan11, LocalSize(64, 1, 1)]
procedure Main;
var
  Index, Tile, TileX, TileY, X, Y, Stride, Destination: Cardinal;
  Pair, SelectorRows, A, B, Selector, Selectors, Color: Cardinal;
  C0, C1, C2, C3: Cardinal;
begin
  Index := GlobalInvocationID.X;
  if Index < Params.BlockCount then
  begin
    Pair := Blocks[2 * Index];
    A := ((Pair and $FF) shl 8) or (Pair shr 8 and $FF);
    B := (Pair shr 8 and $FF00) or (Pair shr 24);
    C0 := Expand565(A);
    C1 := Expand565(B);
    if A > B then
    begin
      C2 := BlendCMPR(C0, C1);
      C3 := BlendCMPR(C1, C0);
    end
    else
    begin
      C3 := ((C0 and $FEFEFE) shr 1) + ((C1 and $FEFEFE) shr 1) +
        (C0 and C1 and $010101);
      C2 := C3 or $FF000000;
    end;

    Tile := Index shr 2;
    TileX := Tile mod Params.TilesPerRow;
    TileY := Tile div Params.TilesPerRow;
    Stride := Params.TilesPerRow * 8;
    Destination := (TileY * 8 + (Index and 2) * 2) * Stride + TileX * 8 + (Index and 1) * 4;
    SelectorRows := Blocks[2 * Index + 1];
    for Y := 0 to 3 do
    begin
      Selectors := SelectorRows shr (Y * 8);
      for X := 0 to 3 do
      begin
        Selector := Selectors shr (6 - X * 2) and 3;
        if Selector = 0 then Color := C0
        else if Selector = 1 then Color := C1
        else if Selector = 2 then Color := C2
        else Color := C3;
        Texels[Destination + Y * Stride + X] := Color;
      end;
    end;
  end;
end;
