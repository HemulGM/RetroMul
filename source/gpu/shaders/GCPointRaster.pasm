type
  TColors = array[0..15] of Integer3;
  TAlphas = array[0..7] of Integer;
  TPointStage = record
    ColorOp, AlphaOp, Flags, Konst, Raster, WrapModes: Cardinal;
    Source: Cardinal;
    TilesPerRow, Width, Height, OriginS, OriginT, StepS, StepT: Integer;
    PaletteSource, PaletteInfo: Cardinal;
  end;
  TSpan = record
    First, Last, FragmentOffset: Integer;
  end;
  TPointMatrix = record
    S, T: array[0..2] of Integer;
    Shift: Integer;
  end;
  TIndirectSamples = array[0..3] of Cardinal;
  TPointDraw = record
    InitialColors: array[0..47] of Integer;
    InitialAlphas: TAlphas;
    Stages: array[0..19] of TPointStage;
    IndirectCommands: array[0..15] of Cardinal;
    IndirectMatrices: array[0..2] of TPointMatrix;
    IndirectMode, IndirectReadMask: Cardinal;
    Color0Offset, Color1Offset, FragmentStride: Integer;
    Spans: array[0..527] of TSpan;
    AxisCount: Integer;
    Axes: array[0..9343] of Integer;
  end;

  TPointParams = record
    Left, Top, Width, Height, StageCount, SampleCenter: Integer;
    ColorMask, PixelFormat, BlendMode, DestAlpha, AlphaTest: Cardinal;
    DepthMode, DepthFormat, EarlyDepth, CompareDepth, StoredDepth, FragmentDepthOffset: Cardinal;
    TrackBounds, FogColor, FogWeight, FogOffset: Cardinal;
    ZTextureControl, ZTextureBias: Cardinal;
    OriginLow, OriginHigh, StepXLow, StepXHigh, StepYLow, StepYHigh, DivisorLow, DivisorHigh, ReciprocalBits: Cardinal;
  end;
  TGroupedPoint = record
    Push: TPointParams;
    CoordinateBase: Integer;
  end;

const
  WriteColor: Cardinal = 1;
  WriteAlpha: Cardinal = 2;
  UseTexture: Cardinal = 4;
  UseRaster: Cardinal = 8;
  ReadTexture: Cardinal = 16;
  MoveColor: Cardinal = 32;
  MoveAlpha: Cardinal = 64;
  KonstColor: Cardinal = 128;
  KonstAlpha: Cardinal = 256;
  LinearFilter: Cardinal = 512;
  AxisTable: Cardinal = 1024;
  FragmentCoords: Cardinal = 2048;
  TextureFormatShift = 12;
  TextureSwapShift = 16;
  MipLevelShift = 4;
  MipFractionShift = 8;
  DynamicRaster: Cardinal = $1000000;
  DynamicMip: Cardinal = $2000000;
  PackedCoords: Cardinal = $4000000;
  FilterLinear: Cardinal = $100;
  FilterOffsetShift = 9;
  EFBWidth = 640;
  EFBHeight = 528;
{$I GCPointMode.pasm}

var
  [Binding(0, 0), ReadOnly]
  PackedTexels: array of Cardinal;
  [Binding(0, 2), ReadOnly]
  Draws: array of TPointDraw;
  [Binding(0, 3), ReadOnly]
  Coordinates: array of Integer;
  [Binding(0, 4)]
  Framebuffer: array of Cardinal;
{$I GCPointDispatchVars.pasm}

{$I GCPointDispatch.pasm}
{$I GCPointDepth.pasm}

function Expand5(Value: Cardinal): Cardinal;
begin
  Result := Value shl 3 or Value shr 2;
end;

function Decode565(Value: Cardinal): Cardinal;
begin
  var Green := Value shr 5 and 63;
  Result := $FF000000 or (Expand5(Value shr 11) shl 16) or
    (Green shl 10) or (Green shr 4 shl 8) or Expand5(Value and 31);
end;

function CMPRTexel(Address, X, Y: Integer): Cardinal;
begin
  var Endpoints := PackedTexels[Address];
  var A := (Endpoints and $FF) shl 8 or (Endpoints shr 8 and $FF);
  var B := (Endpoints shr 8 and $FF00) or (Endpoints shr 24);
  var Selector := PackedTexels[Address + 1] shr (Y * 8 + 6 - X * 2) and 3;
  var C0 := Decode565(A);
  var C1 := Decode565(B);
  if Selector = 0 then
    Exit(C0);
  if Selector = 1 then
    Exit(C1);
  if A <= B then
  begin
    var Middle := ((C0 and $FEFEFE) shr 1) + ((C1 and $FEFEFE) shr 1) + (C0 and C1 and $010101);
    Exit(Middle or (if Selector = 2 then $FF000000 else 0));
  end;
  var W0: Cardinal := if Selector = 2 then 5 else 3;
  var W1: Cardinal := 8 - W0;
  var RB := (W0 * (C0 and $00FF00FF) + W1 * (C1 and $00FF00FF)) shr 3 and $00FF00FF;
  var G := (W0 * (C0 and $0000FF00) + W1 * (C1 and $0000FF00)) shr 3 and $0000FF00;
  Result := $FF000000 or RB or G;
end;

function Decode5A3(Value: Cardinal): Cardinal;
begin
  if Value and $8000 <> 0 then
    Exit($FF000000 or Expand5(Value shr 10 and 31) shl 16 or
      Expand5(Value shr 5 and 31) shl 8 or Expand5(Value and 31));
  Result := (((Value shr 12 and 7) * 255 div 7) shl 24) or
    ((Value shr 8 and 15) * 17 shl 16) or ((Value shr 4 and 15) * 17 shl 8) or ((Value and 15) * 17);
end;

function PaletteTexel(Stage: TPointStage; Index, Fallback: Cardinal): Cardinal;
begin
  if Index >= Stage.PaletteInfo shr 2 then
    Exit($FFFFFFFF);
  var Format := Stage.PaletteInfo and 3;
  if Format = 3 then
    Exit($FF000000 or Fallback);
  var PackedWord := PackedTexels[Stage.PaletteSource + (Index shr 1)] shr ((Index and 1) * 16);
  var Value := (PackedWord and $FF) shl 8 or (PackedWord shr 8 and $FF);
  if Format = 0 then
    Exit((Value and $FF00) shl 16 or ((Value and $FF) * $010101));
  if Format = 1 then
    Exit(Decode565(Value));
  Result := Decode5A3(Value);
end;

function TextureTileWidth(Format: Cardinal): Integer;
begin
  Result := if (Format <= 2) or (Format = 8) or (Format = 9) or (Format = 14) then 8 else 4;
end;

function ReadTexel(Stage: TPointStage; S, T: Integer): Cardinal;
begin
  var Base := Integer(Stage.Source);
  var Format := Stage.Flags shr TextureFormatShift and 15;
  if (Format = 0) or (Format = 8) then
  begin
    var Address := Base + ((T shr 3) * Stage.TilesPerRow + (S shr 3)) * 8 + (T and 7);
    var Intensity := PackedTexels[Address] shr (((S and 7) xor 1) * 4) and $F;
    if Format = 8 then
      Exit(PaletteTexel(Stage, Intensity, Intensity * $111111));
    Exit(Intensity * $11111111);
  end;
  if (Format <= 2) or (Format = 9) then
  begin
    var Address := Base + ((T shr 2) * Stage.TilesPerRow + (S shr 3)) * 8 + (T and 3) * 2 + (S shr 2 and 1);
    var Value := PackedTexels[Address] shr ((S and 3) * 8) and $FF;
    if Format = 9 then
      Exit(PaletteTexel(Stage, Value, Value * $010101));
    if Format = 1 then
      Exit(Value * $01010101);
    Exit(((Value shr 4) * 17 shl 24) or ((Value and 15) * $111111));
  end;
  if Format = 14 then
  begin
    var Address := Base + ((T shr 3) * Stage.TilesPerRow + (S shr 3)) * 8 +
      (S and 4) div 2 + (T and 4);
    Exit(CMPRTexel(Address, S and 3, T and 3));
  end;
  var Tile := (T shr 2) * Stage.TilesPerRow + (S shr 2);
  var Texel := (T and 3) * 4 + (S and 3);
  var Shift := (Texel and 1) * 16;
  if Format = 6 then
  begin
    var Address := Base + Tile * 16 + Texel div 2;
    var AR := PackedTexels[Address] shr Shift;
    var GB := PackedTexels[Address + 8] shr Shift;
    Exit((AR and $FF) shl 24 or (AR shr 8 and $FF) shl 16 or (GB and $FF) shl 8 or (GB shr 8 and $FF));
  end;
  var PackedWord := PackedTexels[Base + Tile * 8 + Texel div 2] shr Shift;
  var Value := (PackedWord and $FF) shl 8 or (PackedWord shr 8 and $FF);
  if Format = 3 then
    Exit((Value and $FF00) shl 16 or ((Value and $FF) * $010101));
  if Format = 4 then
    Exit(Decode565(Value));
  if Format = 10 then
    Exit(PaletteTexel(Stage, Value and $3FFF, 0));
  Result := Decode5A3(Value);
end;

function WrapTexel(Texel, Size, Mode: Integer): Integer;
begin
  if Mode = 0 then
    Exit(Clamp(Texel, 0, Size - 1));
  if (Texel >= 0) and (Texel < Size) then
    Exit(Texel);
  var Period := if Mode = 2 then Size * 2 else Size;
  // Use a nonnegative remainder for both sides of the wrap boundary.
  Result := if Texel < 0 then Period - 1 - ((-1 - Texel) mod Period) else Texel mod Period;
  if Result >= Size then
    Result := Period - 1 - Result;
end;

function LerpTexels(A, B, Weight: Cardinal): Cardinal;
begin
  var Left := 128 - Weight;
  var RB := ((A and $00FF00FF) * Left + (B and $00FF00FF) * Weight) shr 7 and $00FF00FF;
  var AG := ((A shr 8 and $00FF00FF) * Left + (B shr 8 and $00FF00FF) * Weight) shr 7 and $00FF00FF;
  Result := RB or (AG shl 8);
end;

function ReadPointUV(Stage: TPointStage; X, Y, Fragment: Integer): Integer2;
begin
  var Params := ReadPointParams();
  var S := 0;
  var T := 0;
  if Stage.Flags and FragmentCoords <> 0 then
  begin
    var Source := Fragment + Stage.OriginS;
    if Stage.Flags and PackedCoords <> 0 then
    begin
      var Pair := Cardinal(Coordinates[Source]);
      var Bias := PointCoordinateBase() + Stage.OriginT;
      S := Coordinates[Bias] + Integer(Pair and $FFFF);
      T := Coordinates[Bias + 1] + Integer(Pair shr 16);
    end
    else
    begin
      S := Coordinates[Source];
      T := Coordinates[Source + 1];
    end;
  end
  else if Stage.Flags and AxisTable <> 0 then
  begin
    S := Draws[PointDrawIndex()].Axes[Stage.OriginS + X - Params.Left];
    T := Draws[PointDrawIndex()].Axes[Stage.OriginT + Y - Params.Top];
  end
  else
  begin
    S := 4 * (Stage.OriginS * 16 + (X * 16 + Params.SampleCenter) * Stage.StepS);
    T := 4 * (Stage.OriginT * 16 + (Y * 16 + Params.SampleCenter) * Stage.StepT);
  end;
  Result := Integer2(S, T);
end;

function SampleFixed(Stage: TPointStage; S, T: Integer): Cardinal;
begin
  var WrapS := Integer(Stage.WrapModes and 3);
  var WrapT := Integer(Stage.WrapModes shr 2 and 3);
  if Stage.Flags and LinearFilter = 0 then
    Exit(ReadTexel(Stage, WrapTexel(ArithmeticShiftRight(S, 7), Stage.Width, WrapS),
      WrapTexel(ArithmeticShiftRight(T, 7), Stage.Height, WrapT)));

  S := S - 64;
  T := T - 64;
  var BaseS := ArithmeticShiftRight(S, 7);
  var BaseT := ArithmeticShiftRight(T, 7);
  var X0 := WrapTexel(BaseS, Stage.Width, WrapS);
  var X1 := WrapTexel(BaseS + 1, Stage.Width, WrapS);
  var Y0 := WrapTexel(BaseT, Stage.Height, WrapT);
  var Y1 := WrapTexel(BaseT + 1, Stage.Height, WrapT);
  var Top := ReadTexel(Stage, X0, Y0);
  if X0 <> X1 then
    Top := LerpTexels(Top, ReadTexel(Stage, X1, Y0), Cardinal(S and 127));
  if Y0 = Y1 then
    Exit(Top);
  var Bottom := ReadTexel(Stage, X0, Y1);
  if X0 <> X1 then
    Bottom := LerpTexels(Bottom, ReadTexel(Stage, X1, Y1), Cardinal(S and 127));
  Result := LerpTexels(Top, Bottom, Cardinal(T and 127));
end;

function SampleMip(Stage: TPointStage; S, T: Integer): Cardinal;
begin
  var Level := Integer(Stage.WrapModes shr MipLevelShift and 15);
  S := ArithmeticShiftRight(S, Level);
  T := ArithmeticShiftRight(T, Level);
  var Fraction := Stage.WrapModes shr MipFractionShift and 15;
  Result := 0;
  for var Tap := 0 to (if Fraction = 0 then 0 else 1) do
  begin
    var Texel := SampleFixed(Stage, S, T);
    if Tap <> 0 then
      Exit(LerpTexels(Result, Texel, Fraction shl 3));
    Result := Texel;
    if Fraction = 0 then
      Exit;
    var Format := Stage.Flags shr TextureFormatShift and 15;
    var TileWidth := TextureTileWidth(Format);
    var TileHeight := if (Format = 0) or (Format = 8) or (Format = 14) then 8 else 4;
    var TileWords := if Format = 6 then 16 else 8;
    Stage.Source := Stage.Source + Cardinal(((Stage.Height + TileHeight - 1) div TileHeight) * Stage.TilesPerRow * TileWords);
    Stage.Width := Max(1, Stage.Width shr 1);
    Stage.Height := Max(1, Stage.Height shr 1);
    Stage.TilesPerRow := (Stage.Width + TileWidth - 1) div TileWidth;
    S := ArithmeticShiftRight(S, 1);
    T := ArithmeticShiftRight(T, 1);
  end;
end;

function PointQuad(Params: TPointParams; X, Y: Integer): Integer;
begin
  var QuadWidth := (Params.Width + (Params.Left and 1) + 1) div 2;
  Result := ((Y div 2) - (Params.Top div 2)) * QuadWidth + (X div 2) - (Params.Left div 2);
end;

function SampleDynamicMip(Stage: TPointStage; S, T, X, Y: Integer): Cardinal;
begin
  var Quad := PointQuad(ReadPointParams(), X, Y);
  var Entry := Cardinal(Coordinates[PointCoordinateBase() + Integer(Stage.WrapModes shr MipLevelShift) + Quad]);
  var Level := Integer(Entry and 15);
  Stage.Source := Stage.Source + (Entry shr FilterOffsetShift) - Cardinal(Stage.StepT);
  Stage.Flags := (Stage.Flags and not LinearFilter) or (if Entry and FilterLinear <> 0 then LinearFilter else 0);
  Stage.WrapModes := (Stage.WrapModes and 15) or ((Entry and $FF) shl MipLevelShift);
  if Entry and $FF = 0 then
    Exit(SampleFixed(Stage, S, T));
  var Format := Stage.Flags shr TextureFormatShift and 15;
  var TileWidth := TextureTileWidth(Format);
  Stage.Width := Max(1, Stage.Width shr Level);
  Stage.Height := Max(1, Stage.Height shr Level);
  Stage.TilesPerRow := (Stage.Width + TileWidth - 1) div TileWidth;
  Result := SampleMip(Stage, S, T);
end;

function TexelChannel(Texel, Select: Cardinal): Integer;
begin
  var Shift := if Select = 3 then 24 else Integer(2 - Select) * 8;
  Result := Integer(Texel shr Shift and $FF);
end;

function ClampTev(Value: Integer3; Op: Cardinal): Integer3;
begin
  if Op and $80000 <> 0 then
    Result := Clamp(Value, Integer3(0), Integer3(255))
  else
    Result := Clamp(Value, Integer3(-1024), Integer3(1023));
end;

function CompareTev(A, B: Integer; Op: Cardinal): Integer;
begin
  if Op and $40000 <> 0 then
    Result := if A = B then 1 else 0
  else
    Result := if A > B then 1 else 0;
end;

function ComparePacked(A, B: Integer3; Scale, Op: Cardinal): Integer;
begin
  var L := A.Z and $FF;
  var R := B.Z and $FF;
  if Scale >= 1 then
  begin
    L := L or ((A.Y and $FF) shl 8);
    R := R or ((B.Y and $FF) shl 8);
  end;
  if Scale >= 2 then
  begin
    L := L or ((A.X and $FF) shl 16);
    R := R or ((B.X and $FF) shl 16);
  end;
  Result := CompareTev(L, R, Op);
end;

function Combine(A, B, C, D: Integer3; Op: Cardinal): Integer3;
begin
  A := A and Integer3(255);
  B := B and Integer3(255);
  C := C and Integer3(255);
  var Bias := Op shr 16 and 3;
  var Scale := Op shr 20 and 3;
  if Bias = 3 then
  begin
    var Compare: Integer3;
    if Scale = 3 then
      Compare := Integer3(CompareTev(A.X, B.X, Op), CompareTev(A.Y, B.Y, Op), CompareTev(A.Z, B.Z, Op))
    else
      Compare := Integer3(ComparePacked(A, B, Scale, Op));
    Exit(ClampTev(D + C * Compare, Op));
  end;

  if Bias = 1 then
    D := D + 128
  else if Bias = 2 then
    D := D - 128;
  var Subtract := Op and $40000 <> 0;
  var Weight := C + (C shr Integer3(7));
  var Blend := A * (Integer3(256) - Weight) + B * Weight;
  if Scale <> 3 then
  begin
    var Multiplier := 1 shl Integer(Scale);
    var Rounding := if Subtract then 127 else 128;
    Blend := Blend * Multiplier + Rounding;
    D := D * Multiplier;
  end;
  Blend := Blend shr Integer3(8);
  if Subtract then
    Blend := -Blend;
  var Value := D + Blend;
  if Scale = 3 then
    Value := ArithmeticShiftRight(Value, 1);
  Result := ClampTev(Value, Op);
end;

{$I GCPointIndirect.pasm}

function Shade(X, Y, Fragment: Integer; out ZTexel: Cardinal): Cardinal;
begin
  var Params := ReadPointParams();
  var ZStage := Integer(Params.ZTextureControl shr 4) - 1;
  ZTexel := 0;
  var Colors := Default(TColors);
  var Alphas := Default(TAlphas);
  for var I := 0 to 15 do
    Colors[I] := Integer3(Draws[PointDrawIndex()].InitialColors[I * 3], Draws[PointDrawIndex()].InitialColors[I * 3 + 1], Draws[PointDrawIndex()].InitialColors[I * 3 + 2]);
  for var I := 0 to 7 do
    Alphas[I] := Draws[PointDrawIndex()].InitialAlphas[I];
  var ColorDest := 0;
  var AlphaDest := 0;
  var IndirectSamples := Default(TIndirectSamples);
  var Previous := Integer2(0);
  var Indirect := ComputeIndirect;
  if Indirect then
    ReadIndirectSamples(X, Y, Fragment, IndirectSamples);
  for var I := 0 to Params.StageCount - 1 do
  begin
    var Stage := Draws[PointDrawIndex()].Stages[I];
    var ColorOp := Stage.ColorOp;
    var AlphaOp := Stage.AlphaOp;
    var Flags := Stage.Flags;
    var Konst := Stage.Konst;
    var UV := Integer2(0);
    var Bump: Cardinal := 0;
    if Indirect then
    begin
      if Draws[PointDrawIndex()].IndirectMode = 1 then
        UV := ReadPointUV(Stage, X, Y, Fragment);
      UV := IndirectUV(I, UV, Previous, IndirectSamples, Bump);
      Previous := UV;
    end;
    if (Flags and UseTexture <> 0) or (I = ZStage) then
    begin
      var Texel: Cardinal := $FFFFFFFF;
      if ComputeIndirect and (Draws[PointDrawIndex()].IndirectMode = 2) then
        Texel := 0
      else if Flags and ReadTexture <> 0 then
      begin
        if not Indirect then
          UV := ReadPointUV(Stage, X, Y, Fragment);
        if ComputeDynamicMip and (Flags and DynamicMip <> 0) then
          Texel := SampleDynamicMip(Stage, UV.X, UV.Y, X, Y)
        else if ComputeFixedMip and (Stage.WrapModes shr MipLevelShift <> 0) then
          Texel := SampleMip(Stage, UV.X, UV.Y)
        else
          Texel := SampleFixed(Stage, UV.X, UV.Y);
      end;
      if I = ZStage then
        ZTexel := Texel;
      if Flags and UseTexture <> 0 then
      begin
        var Swap := Flags shr TextureSwapShift and $FF;
        var Alpha := TexelChannel(Texel, Swap shr 6);
        Colors[8] := Integer3(TexelChannel(Texel, Swap shr 4 and 3),
          TexelChannel(Texel, Swap shr 2 and 3), TexelChannel(Texel, Swap and 3));
        Colors[9] := Integer3(Alpha);
        Alphas[4] := Alpha;
      end;
    end;
    if Flags and UseRaster <> 0 then
    begin
      var Raster := Stage.Raster;
      if Flags and DynamicRaster <> 0 then
      begin
        var Selector := Raster shr 8;
        var Swap := Raster and $FF;
        case Selector of
          0: Raster := Cardinal(Coordinates[Fragment + Draws[PointDrawIndex()].Color0Offset]);
          1: Raster := Cardinal(Coordinates[Fragment + Draws[PointDrawIndex()].Color1Offset]);
          5: Raster := Bump * $01010101;
          6: Raster := (Bump or (Bump shr 5)) * $01010101;
        else
          Raster := 0;
        end;
        Raster := Cardinal(TexelChannel(Raster, Swap shr 4 and 3)) or
          (Cardinal(TexelChannel(Raster, Swap shr 2 and 3)) shl 8) or
          (Cardinal(TexelChannel(Raster, Swap and 3)) shl 16) or (Cardinal(TexelChannel(Raster, Swap shr 6)) shl 24);
      end;
      var Alpha := Integer(Raster shr 24);
      Colors[10] := Integer3(Integer(Raster and 255), Integer(Raster shr 8 and 255), Integer(Raster shr 16 and 255));
      Colors[11] := Integer3(Alpha);
      Alphas[5] := Alpha;
    end;
    if Flags and KonstColor <> 0 then
      Colors[14] := Integer3(Integer(Konst and 255), Integer(Konst shr 8 and 255), Integer(Konst shr 16 and 255));
    if Flags and KonstAlpha <> 0 then
      Alphas[6] := Integer(Konst shr 24);

    ColorDest := Integer(ColorOp shr 22 and 3) * 2;
    AlphaDest := Integer(AlphaOp shr 22 and 3);
    var AlphaUsesColor := (Flags and WriteAlpha <> 0) and (AlphaOp and $30000 = $30000) and
      (AlphaOp and $300000 <> $300000);
    var AlphaPass := 0;
    if AlphaUsesColor then
      AlphaPass := ComparePacked(Colors[ColorOp shr 12 and 15], Colors[ColorOp shr 8 and 15],
        AlphaOp shr 20 and 3, AlphaOp);
    if Flags and WriteColor <> 0 then
    begin
      var Color := Colors[ColorOp and 15];
      if Flags and MoveColor = 0 then
        Color := Combine(Colors[ColorOp shr 12 and 15], Colors[ColorOp shr 8 and 15],
          Colors[ColorOp shr 4 and 15], Color, ColorOp)
      else if ColorOp and $80000 <> 0 then
        Color := Clamp(Color, Integer3(0), Integer3(255));
      Colors[ColorDest] := Color;
    end;
    if Flags and WriteAlpha <> 0 then
    begin
      var Alpha := Alphas[AlphaOp shr 4 and 7];
      if AlphaUsesColor then
        Alpha := ClampTev(Integer3(Alpha + (Alphas[AlphaOp shr 7 and 7] and $FF) * AlphaPass), AlphaOp).X
      else if Flags and MoveAlpha = 0 then
        Alpha := Combine(Integer3(Alphas[AlphaOp shr 13 and 7]), Integer3(Alphas[AlphaOp shr 10 and 7]),
          Integer3(Alphas[AlphaOp shr 7 and 7]), Integer3(Alpha), AlphaOp).X
      else if AlphaOp and $80000 <> 0 then
        Alpha := Clamp(Alpha, 0, 255);
      Alphas[AlphaDest] := Alpha;
      Colors[AlphaDest * 2 + 1] := Integer3(Alpha);
    end;
  end;
  var RGB := Cardinal3(Colors[ColorDest] and Integer3(255));
  Result := RGB.X or (RGB.Y shl 8) or (RGB.Z shl 16) or (Cardinal(Alphas[AlphaDest] and 255) shl 24);
end;

function ComparePixel(L, R, Rule: Cardinal): Boolean;
begin
  case Rule of
    0: Result := False;
    1: Result := L < R;
    2: Result := L = R;
    3: Result := L <= R;
    4: Result := L > R;
    5: Result := L <> R;
    6: Result := L >= R;
  else
    Result := True;
  end;
end;

function PassesAlphaTest(Alpha, Op: Cardinal): Boolean;
begin
  var A := ComparePixel(Alpha, Op and $FF, Op shr 16 and 7);
  var B := ComparePixel(Alpha, Op shr 8 and $FF, Op shr 19 and 7);
  case Op shr 22 and 3 of
    0: Result := A and B;
    1: Result := A or B;
    2: Result := A <> B;
  else
    Result := A = B;
  end;
end;

function EncodeZ16(Depth, Format: Cardinal): Cardinal;
begin
  if (Format < 1) or (Format > 3) then
    Exit(Depth shr 8);
  var Limit := 12;
  if Format = 1 then
    Limit := 3;
  if Format = 2 then
    Limit := 7;
  var Bits := 15 - Integer(Format);
  var Exponent := 0;
  while (Exponent < Limit) and ((Depth and (Cardinal($800000) shr Exponent)) <> 0) do
    Exponent := Exponent + 1;
  var Shift := 24 - Exponent - Bits;
  if Exponent < Limit then
    Shift := Shift - 1;
  Result := (Cardinal(Exponent) shl Bits) or (Depth shr Shift and Cardinal((1 shl Bits) - 1));
end;

function DecodeZ16(Code, Format: Cardinal): Cardinal;
begin
  if (Format < 1) or (Format > 3) then
    Exit(Code shl 8 or Code shr 8);
  var Limit := 12;
  if Format = 1 then
    Limit := 3;
  if Format = 2 then
    Limit := 7;
  var Bits := 15 - Integer(Format);
  var Exponent := Min(Integer(Code shr Bits), Limit);
  var Shift := 24 - Exponent - Bits;
  if Exponent < Limit then
    Shift := Shift - 1;
  var Prefix := (Cardinal($FFFFFF) shl (24 - Exponent)) and Cardinal($FFFFFF);
  Result := Prefix or ((Code and Cardinal((1 shl Bits) - 1)) shl Shift);
end;

function UnpackEFBColor(Color, Format: Cardinal): Cardinal;
begin
  case Format of
    1:
      begin
        Color := (Color and $FC0000) or (Color shr 2 and $FC00) or (Color shr 4 and $FC) or
          ((Color and $3F) shl 26);
        Result := Color or (Color shr 6 and $03030303);
      end;
    2:
      begin
        Color := Color and $F8FCF8;
        Result := $FF000000 or Color or (Color shr 5 and $070007) or (Color shr 6 and $000300);
      end;
  else
    Result := Color or $FF000000;
  end;
end;

function PackEFBColor(Color, Format: Cardinal): Cardinal;
begin
  case Format of
    1: Result := (Color and $FC0000) or (Color shl 2 and $3F000) or (Color shl 4 and $FC0) or (Color shr 26);
    2: Result := Color and $F8FCF8;
  else
    Result := Color and $FFFFFF;
  end;
end;

function BlendFactor(Rule, Other, SourceAlpha, DestAlpha: Integer): Integer;
begin
  case Rule of
    0: Result := 0;
    1: Result := 255;
    2: Result := Other;
    3: Result := 255 - Other;
    4: Result := SourceAlpha;
    5: Result := 255 - SourceAlpha;
    6: Result := DestAlpha;
  else
    Result := 255 - DestAlpha;
  end;
end;

function BlendColor(Source, Dest, Op: Cardinal): Cardinal;
begin
  Result := 0;
  if Op and 1 = 0 then
  begin
    var Rules := Op shr 12;
    if Rules and 1 <> 0 then
      Result := Source and Dest;
    if Rules and 2 <> 0 then
      Result := Result or (Source and not Dest);
    if Rules and 4 <> 0 then
      Result := Result or (not Source and Dest);
    if Rules and 8 <> 0 then
      Result := Result or not (Source or Dest);
    Exit;
  end;
  var SourceAlpha := Integer(Source shr 24);
  var DestAlpha := Integer(Dest shr 24);
  for var Index := 0 to 3 do
  begin
    var Shift := Index * 8;
    var S := Integer(Source shr Shift and $FF);
    var D := Integer(Dest shr Shift and $FF);
    var Value: Integer;
    if Op and $800 <> 0 then
      Value := Max(0, D - S)
    else
    begin
      var SF := BlendFactor(Integer(Op shr 8 and 7), D, SourceAlpha, DestAlpha);
      var DF := BlendFactor(Integer(Op shr 5 and 7), S, SourceAlpha, DestAlpha);
      Value := Min(255, (S * (SF + (SF shr 7)) + D * (DF + (DF shr 7))) shr 8);
    end;
    Result := Result or (Cardinal(Value) shl Shift);
  end;
end;

function BlendFog(Color, FogColor, Weight: Cardinal): Cardinal;
begin
  var Inverse: Cardinal := 256 - Weight;
  var RB := ((Color and $00FF00FF) * Inverse + (FogColor and $00FF00FF) * Weight) shr 8 and $00FF00FF;
  var G := ((Color and $0000FF00) * Inverse + (FogColor and $0000FF00) * Weight) shr 8 and $0000FF00;
  Result := (Color and $FF000000) or RB or G;
end;

procedure StoreEFB(X, Y, Fragment: Integer);
begin
  var Params := ReadPointParams();
  var Address := Y * EFBWidth + X;
  var DepthAddress := EFBWidth * EFBHeight + Address;
  var WriteDepth := Params.DepthMode and 17 = 17;
  var StoredDepth := Params.StoredDepth;
  var TexturedDepth := Params.ZTextureControl <> 0;
  if (Params.DepthMode and 1 <> 0) and not TexturedDepth then
  begin
    var Rule := Params.DepthMode shr 1 and 7;
    if Rule = 0 then
      Exit;
    var CompareDepth := Params.CompareDepth;
    var PlaneDepth := (Params.DivisorLow or Params.DivisorHigh) <> 0;
    var VaryingDepth := PlaneDepth or (Params.FragmentDepthOffset <> 0);
    if VaryingDepth then
    begin
      if PlaneDepth then
        StoredDepth := InterpolatePlaneDepth(X - Params.Left, Y - Params.Top)
      else
        StoredDepth := Cardinal(Coordinates[PointCoordinateBase() + Integer(Params.FragmentDepthOffset) - 1 + Fragment]);
      CompareDepth := StoredDepth;
      if Params.PixelFormat = 2 then
        CompareDepth := EncodeZ16(StoredDepth, Params.DepthFormat);
    end;
    if Rule <> 7 then
    begin
      var OldDepth := Framebuffer[DepthAddress] and $FFFFFF;
      if Params.PixelFormat = 2 then
        OldDepth := EncodeZ16(OldDepth, Params.DepthFormat);
      if not ComparePixel(CompareDepth, OldDepth, Rule) then
        Exit;
    end;
    if WriteDepth and VaryingDepth and (Params.PixelFormat = 2) then
      StoredDepth := DecodeZ16(CompareDepth, Params.DepthFormat);
    if WriteDepth and (Params.EarlyDepth <> 0) then
      Framebuffer[DepthAddress] := StoredDepth;
  end;
  var Color: Cardinal := 0;
  var ZTexel: Cardinal := 0;
  if Params.StageCount <> 0 then
  begin
    Color := Shade(X, Y, PointCoordinateBase() + Fragment * Draws[PointDrawIndex()].FragmentStride, ZTexel);
    if not PassesAlphaTest(Color shr 24, Params.AlphaTest) then
      Exit;
  end;
  if TexturedDepth then
  begin
    // Late depth uses the raw TEV texture after the alpha test. Z add reads one reference per quad.
    var Reference: Cardinal := 0;
    if Params.ZTextureControl and 3 = 1 then
      if Params.FragmentDepthOffset = 0 then
        Reference := Params.StoredDepth
      else
        Reference := Cardinal(Coordinates[PointCoordinateBase() + Integer(Params.FragmentDepthOffset) - 1 +
          PointQuad(Params, X, Y)]);
    case Params.ZTextureControl shr 2 and 3 of
      0: ZTexel := ZTexel shr 24;
      1: ZTexel := ZTexel shr 16;
    end;
    StoredDepth := (Reference + ZTexel + Params.ZTextureBias) and $FFFFFF;
    var Rule := Params.DepthMode shr 1 and 7;
    if Rule = 0 then
      Exit;
    var CompareDepth := StoredDepth;
    if Params.PixelFormat = 2 then
      CompareDepth := EncodeZ16(StoredDepth, Params.DepthFormat);
    if Rule <> 7 then
    begin
      var OldDepth := Framebuffer[DepthAddress] and $FFFFFF;
      if Params.PixelFormat = 2 then
        OldDepth := EncodeZ16(OldDepth, Params.DepthFormat);
      if not ComparePixel(CompareDepth, OldDepth, Rule) then
        Exit;
    end;
    if WriteDepth and (Params.PixelFormat = 2) then
      StoredDepth := DecodeZ16(CompareDepth, Params.DepthFormat);
  end;
  if Params.TrackBounds <> 0 then
  begin
    // Each bit records one pair of pixels. Reduce the two axes when the guest reads PE.
    const BoundsBase = 2 * EFBWidth * EFBHeight;
    const BoundsY = BoundsBase + (EFBWidth + 63) div 64;
    AtomicOr(Framebuffer[BoundsBase + (X shr 6)], Cardinal(1) shl (X shr 1 and 31));
    AtomicOr(Framebuffer[BoundsY + (Y shr 6)], Cardinal(1) shl (Y shr 1 and 31));
  end;
  if WriteDepth and (Params.EarlyDepth = 0) then
    Framebuffer[DepthAddress] := StoredDepth;

  if Params.ColorMask = 0 then
    Exit;
  var Old := Framebuffer[Address];
  var Weight := Params.FogWeight;
  if Params.FogOffset <> 0 then
    Weight := Cardinal(Coordinates[PointCoordinateBase() + Integer(Params.FogOffset) - 1 + PointQuad(Params, X, Y)]);
  if Weight <> 0 then
    Color := BlendFog(Color, Params.FogColor, Weight);
  if Params.BlendMode and 3 <> 0 then
    Color := BlendColor(Color, UnpackEFBColor(Old, Params.PixelFormat), Params.BlendMode);
  if Params.DestAlpha and $100 <> 0 then
    Color := (Color and $FFFFFF) or ((Params.DestAlpha and $FF) shl 24);
  if (Params.PixelFormat = 1) and (Params.BlendMode and 4 <> 0) then
  begin
    var Threshold := ((X xor Y) and 1) * 2 + (Y and 1);
    Color := Color - (Color shr 6 and $030303) + Cardinal(Threshold) * $010101;
  end;
  Color := PackEFBColor(Color, Params.PixelFormat);
  Framebuffer[Address] := (Old and not Params.ColorMask) or (Color and Params.ColorMask);
end;

[Vulkan11, LocalSize(16, 8, 1)]
procedure Main;
begin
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
