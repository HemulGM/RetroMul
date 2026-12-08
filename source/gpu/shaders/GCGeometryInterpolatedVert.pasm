  [Binding(0, 1), ReadOnly] InterpolantPackets: array of Integer;

function RasterColor(Color: Cardinal): Single4;
begin
  Result := Single4(Single(Color and 255), Single(Color shr 8 and 255),
    Single(Color shr 16 and 255), Single(Color shr 24));
end;

function ReadSTQ(Address: Integer): Single3;
begin
  Result := Single3(BitsToSingle(Cardinal(Coordinates[Address])),
    BitsToSingle(Cardinal(Coordinates[Address + 1])), BitsToSingle(Cardinal(Coordinates[Address + 2])));
end;

function ReadInterpolants(RecordStart, Corner: Integer): TInterpolants;
begin
  var Base := RecordStart and $3FFFFF;
  var PacketBase := InterpolantPackets[(RecordStart shr 22) * (PointPushWords + 1) + PointPushWords];
  var Coords := (Coordinates[PacketBase] - 44) div 9;
  var W := BitsToSingle(Cardinal(Coordinates[Base + 18 + Corner]));
  Result := Default(TInterpolants);
  Result.Color0 := RasterColor(Cardinal(Coordinates[Base + 24 + Corner]));
  Result.Color1 := RasterColor(Cardinal(Coordinates[Base + 27 + Corner]));
  var At := Base + 44 + Corner * 3;
  for var Coordinate := 0 to Min(Coords, 8) - 1 do
    Result.STQ[Coordinate] := ReadSTQ(At + Coordinate * 9) * W;
end;
