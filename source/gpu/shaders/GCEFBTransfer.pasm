const
  EFBWidth = 640;
  EFBHeight = 528;
  EFBReadbackMode = 3;
  CopyRowUnit = 256;

var
  [Binding(0, 0)]
  Framebuffer: array of Cardinal;
  [Binding(0, 1), ReadOnly]
  SourceRows: array of Integer;
  [Binding(0, 2), WriteOnly]
  Output: array of Cardinal;

  [PushConstant]
  Params: record
    X, Y, Width, Height: Integer;
    Mode, PixelFormat, ColorMask, Color, ClearDepth, Depth: Cardinal;
    ClampTop, ClampBottom, UpperWeight, CenterWeight, LowerWeight, Filter: Integer;
    TextureFormat, TextureStep, TextureLuma, BlockWidth, BlockHeight, BlockWords: Integer;
    LinearRows: Integer;
  end;

function UnpackEFBColor(Color: Cardinal): Cardinal;
begin
  case Params.PixelFormat of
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

function FilterChannel(Above, Center, Below: Cardinal): Cardinal;
begin
  var Sum := Integer(Above and $FF) * Params.UpperWeight + Integer(Center and $FF) * Params.CenterWeight +
    Integer(Below and $FF) * Params.LowerWeight;
  Result := Cardinal(Min(Sum shr 6 and $1FF, 255));
end;

function ReadEFBCopyColor(X, Y: Integer): Cardinal;
begin
  Result := Framebuffer[Y * EFBWidth + X];
end;

function ReadXFBSample(X, Position: Integer): Cardinal;
begin
  if Params.LinearRows = 0 then
    Exit(UnpackEFBColor(ReadEFBCopyColor(X, Clamp(Position, Params.ClampTop, Params.ClampBottom))));
  var Clamped := Clamp(Position, Params.ClampTop * CopyRowUnit, Params.ClampBottom * CopyRowUnit);
  var Row := Clamped shr 8;
  var A := UnpackEFBColor(ReadEFBCopyColor(X, Row));
  var Fraction := Cardinal(Clamped and (CopyRowUnit - 1));
  if Fraction = 0 then
    Exit(A);
  var B := UnpackEFBColor(ReadEFBCopyColor(X, Row + 1));
  var Rest := CopyRowUnit - Fraction;
  var Red := ((A shr 16 and $FF) * Rest + (B shr 16 and $FF) * Fraction) shr 8;
  var Green := ((A shr 8 and $FF) * Rest + (B shr 8 and $FF) * Fraction) shr 8;
  var Blue := ((A and $FF) * Rest + (B and $FF) * Fraction) shr 8;
  Result := (Red shl 16) or (Green shl 8) or Blue;
end;

function SampleColor(X, Position: Integer): Cardinal;
begin
  var Center := ReadXFBSample(X, Position);
  if Params.Filter = 0 then
    Exit(Center);
  var Step := 1;
  if Params.LinearRows <> 0 then
    Step := CopyRowUnit;
  var Above := ReadXFBSample(X, Position - Step);
  var Below := ReadXFBSample(X, Position + Step);
  Result := (FilterChannel(Above shr 16, Center shr 16, Below shr 16) shl 16) or
    (FilterChannel(Above shr 8, Center shr 8, Below shr 8) shl 8) or FilterChannel(Above, Center, Below);
end;

function Luma(Color: Cardinal): Cardinal;
begin
  Result := (((Color shr 16 and $FF) * 66 + (Color shr 8 and $FF) * 129 +
    (Color and $FF) * 25 + 128) shr 8) + 16;
end;

function EncodeYUV(A, B: Cardinal): Cardinal;
begin
  var Red := Integer((A shr 16 and $FF) + (B shr 16 and $FF));
  var Green := Integer((A shr 8 and $FF) + (B shr 8 and $FF));
  var Blue := Integer((A and $FF) + (B and $FF));
  var U := Cardinal((128 * 512 + 256 - 38 * Red - 74 * Green + 112 * Blue) shr 9);
  var V := Cardinal((128 * 512 + 256 + 112 * Red - 94 * Green - 18 * Blue) shr 9);
  Result := Luma(A) or (U shl 8) or (Luma(B) shl 16) or (V shl 24);
end;

function ReadCopyDepth(X, Y: Integer): Cardinal;
begin
  var Address := EFBWidth * EFBHeight + Clamp(Y, Params.ClampTop, Params.ClampBottom) * EFBWidth + X;
  Result := Framebuffer[Address];
end;

function DepthTexturePixel(X, Y: Integer): Cardinal;
begin
  var Center := ReadCopyDepth(X, Y);
  // Z16 copies the upper two depth bytes with separate channel filters.
  if Params.Filter = 0 then
    Exit(Center);
  var Above := ReadCopyDepth(X, Y - 1);
  var Below := ReadCopyDepth(X, Y + 1);
  Result := (FilterChannel(Above shr 16, Center shr 16, Below shr 16) shl 16) or
    (FilterChannel(Above shr 8, Center shr 8, Below shr 8) shl 8);
end;

function TexturePixel(TileX, TileY, Texel: Integer): Cardinal;
begin
  var X := Params.X + (TileX * Params.BlockWidth + Texel mod Params.BlockWidth) * Params.TextureStep;
  var Y := Params.Y + (TileY * Params.BlockHeight + Texel div Params.BlockWidth) * Params.TextureStep;
  if Params.PixelFormat = 3 then
    Exit(DepthTexturePixel(X, Y));
  if (X >= EFBWidth) or (Y >= EFBHeight) then
    Exit(0);
  Result := UnpackEFBColor(ReadEFBCopyColor(X, Y));
end;

function PackTexturePixel(Color: Cardinal; Plane: Integer): Cardinal;
begin
  var R := Color shr 16 and $FF;
  var G := Color shr 8 and $FF;
  var B := Color and $FF;
  var A := Color shr 24;
  var Intensity := R;
  if Params.TextureLuma <> 0 then
    Intensity := Luma(Color);
  case Params.TextureFormat of
    0: Result := Intensity shr 4;
    1: Result := Intensity;
    2: Result := (A and $F0) or (Intensity shr 4);
    3: Result := (A shl 8) or Intensity;
    4: Result := (Color shr 8 and $F800) or (Color shr 5 and $7E0) or (Color shr 3 and $1F);
    5:
      if A >= $E0 then
        Result := $8000 or (Color shr 9 and $7C00) or (Color shr 6 and $03E0) or (Color shr 3 and $1F)
      else
        Result := (Color shr 17 and $7000) or (Color shr 8 and $0F00) or (Color shr 4 and $F0) or (Color shr 4 and $F);
    6:
      if Plane = 0 then
        Result := (A shl 8) or R
      else
        Result := (G shl 8) or B;
    7: Result := A;
    8: Result := R;
    9: Result := G;
    10: Result := B;
    11: Result := (G shl 8) or R;
  else
    Result := (B shl 8) or G;
  end;
end;

function TextureWord(X, TileY: Integer): Cardinal;
begin
  var TileX := X div Params.BlockWords;
  var WordIndex := X mod Params.BlockWords;
  Result := 0;
  case Params.TextureFormat of
    0:
      for var I := 0 to 7 do
        Result := Result or (PackTexturePixel(TexturePixel(TileX, TileY, WordIndex * 8 + I), 0)
          shl ((I xor 1) * 4));
    1, 2, 7, 8, 9, 10:
      for var I := 0 to 3 do
        Result := Result or (PackTexturePixel(TexturePixel(TileX, TileY, WordIndex * 4 + I), 0) shl (I * 8));
  else
    var Plane := WordIndex div 8;
    var Texel := (WordIndex mod 8) * 2;
    var A := PackTexturePixel(TexturePixel(TileX, TileY, Texel), Plane);
    var B := PackTexturePixel(TexturePixel(TileX, TileY, Texel + 1), Plane);
    Result := (A shr 8) or ((A and $FF) shl 8) or ((B shr 8) shl 16) or ((B and $FF) shl 24);
  end;
end;

[Vulkan11, LocalSize(16, 8, 1)]
procedure Main;
begin
  var X := Integer(GlobalInvocationID.X);
  var Y := Integer(GlobalInvocationID.Y);
  if Params.Mode = 0 then
  begin
    var Pairs := (Params.Width + 1) div 2;
    if (X < Pairs) and (Y < Params.Height) then
    begin
      var SourceY := SourceRows[Y];
      var A := SampleColor(Params.X + X * 2, SourceY);
      var B := SampleColor(Params.X + Min(Params.Width - 1, X * 2 + 1), SourceY);
      Output[Y * Pairs + X] := EncodeYUV(A, B);
    end;
  end
  else if Params.Mode = 2 then
  begin
    if (X < Params.Width) and (Y < Params.Height) then
      Output[Y * Params.Width + X] := TextureWord(X, Y);
  end
  else if Params.Mode = EFBReadbackMode then
  begin
    // Each workgroup packs one strip of the row-major EFB.
    var Plan := (Y div 8) * 4;
    var Source := SourceRows[Plan];
    var Destination := SourceRows[Plan + 1];
    var Pitch := SourceRows[Plan + 2];
    var Rows := SourceRows[Plan + 3];
    var Row := Y mod 8;
    while Row < Rows do
    begin
      var Column := X;
      while Column < Pitch do
      begin
        Output[Destination + Row * Pitch + Column] := Framebuffer[Source + Row * EFBWidth + Column];
        Column := Column + 16;
      end;
      Row := Row + 8;
    end;
  end
  else if (X < Params.Width) and (Y < Params.Height) then
  begin
    var Address := (Params.Y + Y) * EFBWidth + Params.X + X;
    if Params.ColorMask <> 0 then
      Framebuffer[Address] := (Framebuffer[Address] and not Params.ColorMask) or Params.Color;
    if Params.ClearDepth <> 0 then
      Framebuffer[EFBWidth * EFBHeight + Address] := Params.Depth;
  end;
end;
