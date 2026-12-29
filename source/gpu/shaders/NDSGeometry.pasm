var
  [Binding(0, 0), ReadOnly] Triangles: array of Cardinal;
  [Binding(0, 1), ReadOnly] Bins: array of Cardinal;
  [Binding(0, 2), ReadOnly] Textures: array of Cardinal;
  [Binding(0, 3), WriteOnly] Pixels: array of Cardinal;
  [PushConstant] State: record
    Scale, Clear, Control, AlphaTest, WBuffer: Cardinal;
    ClearZ: Single;
  end;

function F(Index: Cardinal): Single;
begin
  Result := BitsToSingle(Triangles[Index]);
end;

function Coord(U: Single; Size, Mode: Integer): Integer;
begin
  var I := Integer(U);
  if Single(I) > U then
    I := I - 1;
  if Mode and 1 = 0 then
    Exit(Clamp(I, 0, Size - 1));
  // A scaled texture can have a non-power-of-two width or height.
  var Period := Size;
  if Mode and 4 <> 0 then
    Period := Size * 2;
  I := I mod Period;
  if I < 0 then
    I := I + Period;
  if I >= Size then
    I := Period - 1 - I;
  Result := I;
end;

function Interpolate(Index: Cardinal; A, B, C: Single): Single;
begin
  Result := A * F(Index) + B * F(Index + 9) + C * F(Index + 18);
end;

function FogDensity(Depth: Single): Cardinal;
begin
  var Step := 1024 shr Integer((State.Control shr 8) and 15);
  var Delta: Single := (Depth + 1.0) * 16383.5 - Single(Bins[226]);
  if Step = 0 then
  begin
    if Delta <= 0.0 then
      Exit(Bins[193] shr 16);
    Exit(Bins[224] shr 16);
  end;
  var Position: Single := Clamp(Delta / Single(Step) - 1.0, 0.0, 31.0);
  var Slot := Cardinal(Position);
  var Part: Single := Position - Single(Slot);
  Result := Cardinal(Single(Bins[193 + Slot] shr 16) * (1.0 - Part) +
    Single(Bins[193 + Min(Slot + 1, 31)] shr 16) * Part);
end;

[Vulkan11, LocalSize(8, 8, 1)]
procedure Main;
begin
  var X := GlobalInvocationID.X;
  var Y := GlobalInvocationID.Y;
  var PX: Single := (Single(X) + 0.5) / Single(State.Scale);
  var PY: Single := (Single(Y) + 0.5) / Single(State.Scale);
  var Tile := (Y div State.Scale div 16) * 16 + X div State.Scale div 16;
  var Depth: Single := State.ClearZ;
  var Color := State.Clear and $7FFF;
  var Alpha := (State.Clear shr 16) and 31;
  var TranslucentID := Cardinal(255);
  var PolygonID := (State.Clear shr 24) and 63;
  var Fog := State.Clear and $8000 <> 0;
  var Shadow := False;
  var I := Bins[Tile];
  while I < Bins[Tile + 1] do
  begin
    var Base := Bins[I] * 32;
    I := I + 1;
    var Inverse: Single := F(Base + 27);
    var A: Single := ((PX - F(Base + 9)) * (F(Base + 19) - F(Base + 10)) -
      (PY - F(Base + 10)) * (F(Base + 18) - F(Base + 9))) * Inverse;
    var B: Single := ((PX - F(Base + 18)) * (F(Base + 1) - F(Base + 19)) -
      (PY - F(Base + 19)) * (F(Base) - F(Base + 18))) * Inverse;
    var C: Single := 1.0 - A - B;
    if (A < 0.0) or (B < 0.0) or (C < 0.0) then
      Continue;
    var Attr := Triangles[Base + 28];
    var Reciprocal: Single := Interpolate(Base + 3, A, B, C);
    var Z: Single := Interpolate(Base + 2, A, B, C);
    if (Abs(Reciprocal) < 0.000001) or (Z < -1.0) or (Z > 1.0) then
      Continue;
    if State.WBuffer <> 0 then
      Z := 2.0 / (Reciprocal * 4095.875) - 1.0;
    var Pass := Z < Depth;
    if Attr and $4000 <> 0 then
      Pass := Abs(Z - Depth) <= 0.000030518;
    var Mode := (Attr shr 4) and 3;
    var ID := (Attr shr 24) and 63;
    if Mode = 3 then
    begin
      if ID = 0 then
      begin
        if not Pass then
          Shadow := True;
        Continue;
      end;
      if not Shadow or (PolygonID = ID) then
        Continue;
    end;
    if not Pass then
      Continue;
    var PA := (Attr shr 16) and 31;
    if PA = 0 then
    begin
      var Width: Single := Max(F(Base), Max(F(Base + 9), F(Base + 18))) - Min(F(Base), Min(F(Base + 9), F(Base + 18)));
      var Height: Single := Max(F(Base + 1), Max(F(Base + 10), F(Base + 19))) - Min(F(Base + 1), Min(F(Base + 10), F(Base + 19)));
      if Min(A, Min(B, C)) * (Min(Width, Height) + 1.0) > 1.0 then
        Continue;
      PA := 31;
    end;
    var Tex := Triangles[Base + 29];
    var Sampling := Triangles[Base + 31];
    var Factor := Integer(Sampling and 255);
    var RGBA := Cardinal($FFFFFFFF);
    if Factor <> 0 then
    begin
      var W := (8 shl Integer((Tex shr 20) and 7)) * Factor;
      var H := (8 shl Integer((Tex shr 23) and 7)) * Factor;
      var U: Single := Interpolate(Base + 4, A, B, C) / Reciprocal;
      var V: Single := Interpolate(Base + 5, A, B, C) / Reciprocal;
      var TX := Coord(U * Single(Factor), W, Integer(Tex shr 16));
      var TY := Coord(V * Single(Factor), H, Integer(Tex shr 17));
      RGBA := Textures[Triangles[Base + 30] + Cardinal(TY * W + TX)];
      // Opaque backing shares filtered RGB with its keyed foreground.
      if Sampling and $100 <> 0 then
        RGBA := RGBA or $FF000000;
    end;
    var TA := RGBA shr 27;
    var Opacity := ((PA + 1) * (TA + 1) - 1) shr 5;
    if Mode = 1 then
      Opacity := PA;
    if (Opacity = 0) or ((State.Control and 4 <> 0) and (Opacity <= State.AlphaTest)) then
      Continue;
    if (Opacity < 31) and (ID = TranslucentID) then
      Continue;
    var Blend := (Opacity < 31) and (State.Control and 8 <> 0) and (Alpha <> 0);
    var OutputColor := Cardinal(0);
    var Toon := Bins[193 + Cardinal(Clamp(RoundEven(Interpolate(Base + 6, A, B, C)), 0.0, 31.0))];
    for var Channel := 0 to 2 do
    begin
      var TC := (RGBA shr (Channel * 8 + 3)) and 31;
      var VC := Cardinal(Clamp(Integer(RoundEven(Interpolate(Base + 6 + Cardinal(Channel), A, B, C))), 0, 31));
      if Mode = 2 then
        VC := (Toon shr (Channel * 5)) and 31;
      var Component := ((TC + 1) * (VC + 1) - 1) shr 5;
      if (Mode = 2) and (State.Control and 2 <> 0) then
        Component := Min(Component + VC, 31);
      if Mode = 1 then
      begin
        if (Factor = 0) or (TA = 0) then
          Component := VC
        else
          Component := (TC * (TA + 1) + VC * (31 - TA)) shr 5;
      end;
      if Blend then
        Component := (Component * (Opacity + 1) + ((Color shr (Channel * 5)) and 31) * (31 - Opacity)) shr 5;
      OutputColor := OutputColor or (Component shl (Channel * 5));
    end;
    Color := OutputColor;
    if Blend then
      Alpha := Max(Alpha, Opacity)
    else
      Alpha := Opacity;
    if Opacity < 31 then
    begin
      TranslucentID := ID;
      Fog := Fog and (Attr and $8000 <> 0);
    end
    else
    begin
      PolygonID := ID;
      Fog := Attr and $8000 <> 0;
    end;
    if (Opacity = 31) or (Attr and $800 <> 0) then
      Depth := Z;
  end;
  if Fog and (State.Control and $80 <> 0) then
  begin
    var Density := FogDensity(Depth);
    if Density = 127 then
      Density := 128;
    var FogColor := Bins[225];
    if State.Control and $40 = 0 then
    begin
      var Fogged := Cardinal(0);
      for var K := 0 to 2 do
      begin
        var Source := (Color shr (K * 5)) and 31;
        var Target := (FogColor shr (K * 5)) and 31;
        Fogged := Fogged or (((Source * (128 - Density) + Target * Density) shr 7) shl (K * 5));
      end;
      Color := Fogged;
    end;
    Alpha := (Alpha * (128 - Density) + ((FogColor shr 16) and 31) * Density) shr 7;
  end;
  Pixels[Y * 256 * State.Scale + X] := Color or (Alpha shl 16);
end;
