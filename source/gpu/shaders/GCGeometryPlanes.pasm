function ClipDistance(Position: Single4; Plane: Integer): Single;
begin
  case Plane of
    0: Result := Position.X + Position.W;
    1: Result := Position.W - Position.X;
    2: Result := Position.Y + Position.W;
    3: Result := Position.W - Position.Y;
    4: Result := Single(Double(Position.Z) * 0.9999999d + Double(Position.W));
  else
    Result := -Position.Z;
  end;
end;

function PositiveW(Position: Single4): Boolean;
begin
  Result := Position.W >= 1.0E-30;
end;

function ContainsClipVertex(Position: Single4): Boolean;
begin
  Result := PositiveW(Position) and
    (Abs(Position.X) <= Position.W) and (Abs(Position.Y) <= Position.W) and
    (ClipDistance(Position, 4) >= 0.0) and (ClipDistance(Position, 5) >= 0.0);
end;
