function ReadEFBColor(X, Y, Address: Integer): Cardinal;
begin
  Result := ImageLoad(ResidentColor, Integer2(X, Y)).X;
end;

procedure WriteEFBColor(X, Y, Address: Integer; Value: Cardinal; DepthWritten: Boolean);
begin
  if DepthWritten then
    Value := Value or $01000000;
  ImageStore(ResidentColor, Integer2(X, Y), Cardinal4(Value, 0, 0, 0));
end;

function ReadEFBDepth(Address: Integer): Cardinal;
begin
  Result := ResidentDepth[Address - EFBWidth * EFBHeight] - $3E800000;
end;

procedure WriteEFBDepth(Address: Integer; Value: Cardinal);
begin
  ResidentDepth[Address - EFBWidth * EFBHeight] := $3E800000 + Value;
end;

procedure MarkEFBDepth(X, Y: Integer);
begin
  // A depth-only write still needs a marker for the EFB transfer.
  var Pixel := Integer2(X, Y);
  var Color := ImageLoad(ResidentColor, Pixel).X;
  ImageStore(ResidentColor, Pixel, Cardinal4(Color or $01000000, 0, 0, 0));
end;
