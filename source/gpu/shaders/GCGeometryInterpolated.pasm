function GeometryNativeColor(Channel: Integer): Single4;
begin
  Result := if Channel = 0 then NativeColor0 else NativeColor1;
end;

function GeometryRoundColor(Value: Double; Candidate: Single): Cardinal;
begin
  var Rounded := Clamp(RoundEven(Candidate), 0.0, 255.0);
  if Abs(Value - Double(Rounded)) < 0.5d then
    Exit(Cardinal(Rounded));
  // Half-integers and hardware roundoff use the exact GX result.
  Result := Cardinal(Clamp(RoundEven(Value), 0.0, 255.0));
end;

function GeometryNativeSTQ(Coordinate: Integer): Single3;
begin
  case Coordinate of
    0: Result := NativeSTQ0;
    1: Result := NativeSTQ1;
    2: Result := NativeSTQ2;
    3: Result := NativeSTQ3;
    4: Result := NativeSTQ4;
    5: Result := NativeSTQ5;
    6: Result := NativeSTQ6;
  else
    Result := NativeSTQ7;
  end;
end;

function GeometryRoundUV(Numerator, Q: Double; Estimate: Single; Scale: Integer): Integer;
begin
  // Certify the integer texture bucket without dividing the reference S or T
  // by Q. Leave room for GX's Single conversion and the Double arithmetic.
  var Scaled := Estimate * Single(Scale);
  var Denominator := Abs(Q);
  if (Scale > 0) and (Abs(Scaled) < 9999998.0d) and
    (Denominator >= 0.00000000023283064365386962890625d) and (Denominator <= 4294967296.0d) then
  begin
    var Bucket := Double(Floor(Scaled * 128.0));
    var Margin := (Abs(Bucket) + 2.0d) * 0.00000095367431640625d;
    var Sample := Numerator * (Double(Scale) * 128.0d);
    var Distance := Abs(Sample - (Bucket + 0.5d) * Q);
    if Distance < (0.5d - Margin) * Denominator then
      Exit(Integer(Bucket));
  end;
  if Q = 1.0d then
    Exit(GeometryQuantize(Single(Numerator), Scale));
  Result := GeometryQuantize(Single(Numerator / Q), Scale);
end;
