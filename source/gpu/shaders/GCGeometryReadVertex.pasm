function ClipFloat(Offset: Integer): Single;
begin
  Result := BitsToSingle(Cardinal(ClipInput[Offset]));
end;

function ReadClipVertexHeader(Index, ClipBase: Integer): TClipVertex;
begin
  Result := Default(TClipVertex);
  var Offset := ClipBase + Index * ClipWords;
  Result.Position := Single4(ClipFloat(Offset), ClipFloat(Offset + 1), ClipFloat(Offset + 2), ClipFloat(Offset + 3));
  Result.Color0 := Cardinal(ClipInput[Offset + 28]);
  Result.Color1 := Cardinal(ClipInput[Offset + 29]);
end;

function ReadClipVertex(Index, ClipBase: Integer): TClipVertex;
begin
  Result := ReadClipVertexHeader(Index, ClipBase);
  var Offset := ClipBase + Index * ClipWords;
  for var Coord := 0 to 7 do
  begin
    var At := Offset + 4 + Coord * 3;
    Result.TexCoords[Coord] := Single3(ClipFloat(At), ClipFloat(At + 1), ClipFloat(At + 2));
  end;
end;

