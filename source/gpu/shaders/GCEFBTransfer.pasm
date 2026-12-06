const
  EFBWidth = 640;
  EFBHeight = 528;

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
  end;

function UnpackRGB(Color: Cardinal): Cardinal;
begin
  case Params.PixelFormat of
    1:
      begin
        Color := (Color and $FC0000) or (Color shr 2 and $FC00) or (Color shr 4 and $FC);
        Result := Color or (Color shr 6 and $030303);
      end;
    2:
      begin
        Color := Color and $F8FCF8;
        Result := Color or (Color shr 5 and $070007) or (Color shr 6 and $000300);
      end;
  else
    Result := Color and $FFFFFF;
  end;
end;

function FilterChannel(Above, Center, Below: Cardinal): Cardinal;
begin
  var Sum := Integer(Above and $FF) * Params.UpperWeight + Integer(Center and $FF) * Params.CenterWeight +
    Integer(Below and $FF) * Params.LowerWeight;
  Result := Cardinal(Min(Sum shr 6 and $1FF, 255));
end;

function SampleColor(X, Y: Integer): Cardinal;
begin
  var Center := UnpackRGB(Framebuffer[Y * EFBWidth + X]);
  if Params.Filter = 0 then
    Exit(Center);
  var Above := UnpackRGB(Framebuffer[Max(Params.ClampTop, Y - 1) * EFBWidth + X]);
  var Below := UnpackRGB(Framebuffer[Min(Params.ClampBottom, Y + 1) * EFBWidth + X]);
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
  var Red := Integer((A shr 16 and $FF) + (B shr 16 and $FF)) div 2;
  var Green := Integer((A shr 8 and $FF) + (B shr 8 and $FF)) div 2;
  var Blue := Integer((A and $FF) + (B and $FF)) div 2;
  var U := Cardinal(Clamp(128 + (-38 * Red - 74 * Green + 112 * Blue) div 256, 0, 255));
  var V := Cardinal(Clamp(128 + (112 * Red - 94 * Green - 18 * Blue) div 256, 0, 255));
  Result := Luma(A) or (U shl 8) or (Luma(B) shl 16) or (V shl 24);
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
  else if (X < Params.Width) and (Y < Params.Height) then
  begin
    var Address := (Params.Y + Y) * EFBWidth + Params.X + X;
    if Params.ColorMask <> 0 then
      Framebuffer[Address] := (Framebuffer[Address] and not Params.ColorMask) or Params.Color;
    if Params.ClearDepth <> 0 then
      Framebuffer[EFBWidth * EFBHeight + Address] := Params.Depth;
  end;
end;
