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
