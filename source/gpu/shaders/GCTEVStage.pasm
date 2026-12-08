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
        begin
          if ComputeGeometry then
          begin
            // All TEV stages sample the same fragment of this triangle.
            if not HasTextureWeights then
            begin
              TextureWeights := GeometryTextureWeights(X, Y, Fragment);
              HasTextureWeights := True;
            end;
            if ComputeInterpolatedGeometry and (Cardinal(Stage.StepS) < 16384) and (Cardinal(Stage.StepT) < 16384) then
            begin
              // A confirmed coordinate can feed more than one texture, with its own wrap and filter.
              var Coord := Cardinal(Stage.OriginS and 7);
              var Slot := Coord and 1;
              var Key := 1 + (Coord or (Cardinal(Stage.StepS) shl 3) or (Cardinal(Stage.StepT) shl 17));
              if VerifiedUVs[Slot].Key <> Key then
              begin
                VerifiedUVs[Slot].UV := GeometryUVWeighted(Stage, Fragment, TextureWeights);
                VerifiedUVs[Slot].Key := Key;
              end;
              UV := VerifiedUVs[Slot].UV;
            end
            else
              UV := GeometryUVWeighted(Stage, Fragment, TextureWeights);
          end
          else
            UV := ReadPointUV(Stage, X, Y, Fragment);
        end;
        if ComputeGeometry then
          Texel := SampleGeometry(Stage, UV, X, Y, Fragment, I)
        else if ComputeDynamicMip and (Flags and DynamicMip <> 0) then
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
          0:
            if ComputeInterpolatedGeometry then
            begin
              if VerifiedRasterMask and 1 = 0 then
              begin
                VerifiedRaster.X := GeometryColor(X, Y, Fragment, 0);
                VerifiedRasterMask := VerifiedRasterMask or 1;
              end;
              Raster := VerifiedRaster.X;
            end
            else if ComputeGeometry then
              Raster := GeometryColor(X, Y, Fragment, 0)
            else
              Raster := Cardinal(Coordinates[Fragment + Draws[PointDrawIndex()].Color0Offset]);
          1:
            if ComputeInterpolatedGeometry then
            begin
              if VerifiedRasterMask and 2 = 0 then
              begin
                VerifiedRaster.Y := GeometryColor(X, Y, Fragment, 1);
                VerifiedRasterMask := VerifiedRasterMask or 2;
              end;
              Raster := VerifiedRaster.Y;
            end
            else if ComputeGeometry then
              Raster := GeometryColor(X, Y, Fragment, 1)
            else
              Raster := Cardinal(Coordinates[Fragment + Draws[PointDrawIndex()].Color1Offset]);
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
