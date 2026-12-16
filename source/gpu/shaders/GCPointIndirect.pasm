procedure ReadIndirectSamples(X, Y, Fragment: Integer; var Samples: TIndirectSamples);
begin
  for var I := 0 to 3 do
    if Draws[PointDrawIndex()].IndirectReadMask and (Cardinal(1) shl I) <> 0 then
    begin
      var Stage := Draws[PointDrawIndex()].Stages[16 + I];
      var UV := Integer2(0);
      if Draws[PointDrawIndex()].IndirectMode = 1 then
        UV := ReadPointUV(Stage, X, Y, Fragment);
      if ComputeGeometry then
      begin
        UV := Integer2(ArithmeticShiftRight(UV.X, Stage.OriginS shr 8 and 15),
          ArithmeticShiftRight(UV.Y, Stage.OriginS shr 12 and 15));
        if ComputeGeometryMip and (Stage.Flags and GeometryLOD <> 0) then
          Samples[I] := SampleGeometryMip(Stage, UV, GeometryFilter(Stage, X, Y, Fragment))
        else
          Samples[I] := SampleFixed(Stage, UV.X, UV.Y);
      end
      else
        Samples[I] := SampleFixed(Stage, ArithmeticShiftRight(UV.X, Stage.StepS),
          ArithmeticShiftRight(UV.Y, Stage.StepT));
    end;
end;

function IndirectSigned(Value: Integer): Integer;
begin
  Result := (Value and $7FFFFF) - (Value and $800000);
end;

function IndirectWrap(Value, Mode: Integer): Integer;
begin
  if Mode = 0 then
    Exit(Value);
  if Mode >= 6 then
    Exit(0);
  Result := Value and ((1 shl (16 - Mode)) - 1);
end;

function IndirectScale(Value, Shift: Integer): Integer;
begin
  if Shift > 0 then
    Exit(ArithmeticShiftRight(Value, Shift));
  if Shift <= -24 then
    Exit(0);
  Result := IndirectSigned(Value shl (-Shift));
end;

function IndirectUV(Index: Integer; Incoming, Previous: Integer2; const Samples: TIndirectSamples;
  var Bump: Cardinal): Integer2;
begin
  Incoming := Integer2(IndirectSigned(Incoming.X), IndirectSigned(Incoming.Y));
  var Offset := Integer2(0);
  var Command := Draws[PointDrawIndex()].IndirectCommands[Index];
  var IndirectMap := Integer(Command and 3);
  if Draws[PointDrawIndex()].IndirectReadMask and (Cardinal(1) shl IndirectMap) <> 0 then
  begin
    var Format := Integer(Command shr 2 and 3);
    var Texel := Samples[IndirectMap];
    // Offset map channels are read in A, B, G order.
    var Components := Integer3(Integer(Texel shr 24), Integer(Texel and $FF), Integer(Texel shr 8 and $FF));
    var BumpSelect := Integer(Command shr 7 and 3);
    if (Index <> 0) and (BumpSelect <> 0) then
    begin
      var Component := Components.X;
      if BumpSelect = 2 then
        Component := Components.Y;
      if BumpSelect = 3 then
        Component := Components.Z;
      var AlphaShift := if Format = 0 then 0 else 6 - Format;
      Bump := Cardinal((Component shl AlphaShift) and $F8);
    end;

    var MatrixIndex := Integer(Command shr 9 and 3);
    var MatrixType := Integer(Command shr 11 and 3);
    if (MatrixIndex <> 0) and (MatrixType <> 3) then
    begin
      var FormatShift := if Format = 0 then 0 else Format + 2;
      var Bias := if Format = 0 then -128 else 1;
      Components := Components shr Integer3(FormatShift);
      if Command and $10 <> 0 then
        Components.X := Components.X + Bias;
      if Command and $20 <> 0 then
        Components.Y := Components.Y + Bias;
      if Command and $40 <> 0 then
        Components.Z := Components.Z + Bias;
      var Matrix := Draws[PointDrawIndex()].IndirectMatrices[MatrixIndex - 1];
      if MatrixType = 0 then
      begin
        Offset.X := ArithmeticShiftRight(Matrix.S[0] * Components.X + Matrix.S[1] * Components.Y + Matrix.S[2] * Components.Z, 3);
        Offset.Y := ArithmeticShiftRight(Matrix.T[0] * Components.X + Matrix.T[1] * Components.Y + Matrix.T[2] * Components.Z, 3);
      end
      else
      begin
        var Component := if MatrixType = 1 then Components.X else Components.Y;
        Offset.X := ArithmeticShiftRight(Incoming.X * Component, 8);
        Offset.Y := ArithmeticShiftRight(Incoming.Y * Component, 8);
      end;
      Offset := Integer2(IndirectScale(Offset.X, Matrix.Shift), IndirectScale(Offset.Y, Matrix.Shift));
    end;
  end;
  Incoming.X := IndirectWrap(Incoming.X, Integer(Command shr 13 and 7)) + Offset.X;
  Incoming.Y := IndirectWrap(Incoming.Y, Integer(Command shr 16 and 7)) + Offset.Y;
  if Command and $100000 <> 0 then
    Incoming := Incoming + Previous;
  Result := Integer2(IndirectSigned(Incoming.X), IndirectSigned(Incoming.Y));
end;
