const
  EFBWidth = 640;
  DepthBase = EFBWidth * 528;
  PokeColor = 5;
  PokeDepth = 6;

var
  [Binding(0, 0)]
  Framebuffer: array of Cardinal;
  [Binding(0, 1)]
  FloatDepth: array of Cardinal;

  [PushConstant]
  Params: record
    Left, Top, Width, Height: Integer;
    Mode, ColorMask, Color, Depth: Cardinal;
    PixelFormat, BlendMode, DestAlpha, ZMode, DepthFormat: Cardinal;
  end;

{$I GCEFBAttachmentColor.pasm}
{$I GCEFBPixelOps.pasm}

procedure PokeEFB(Pixel: Integer2; Address: Integer);
begin
  var Previous := ReadAttachmentColor(Pixel, Address);
  if Params.Mode = PokeColor then
  begin
    var Color := Params.Color;
    if Params.BlendMode and 3 <> 0 then
      Color := BlendColor(Color, UnpackEFBColor(Previous, Params.PixelFormat), Params.BlendMode);
    if Params.DestAlpha and $100 <> 0 then
      Color := (Color and $FFFFFF) or ((Params.DestAlpha and $FF) shl 24);
    Color := PackEFBColor(Color, Params.PixelFormat);
    WriteAttachmentColor(Pixel, Address, (Previous and not Params.ColorMask) or (Color and Params.ColorMask));
    Exit;
  end;

  var OldDepth := Framebuffer[DepthBase + Address] and $FFFFFF;
  if Previous shr 24 <> 0 then
    OldDepth := FloatDepth[Address] - $3E800000;
  var Value := Params.Depth and $FFFFFF;
  var CompareValue := Value;
  if Params.PixelFormat = 2 then
  begin
    CompareValue := Value and $FFFF;
    OldDepth := EncodeZ16(OldDepth, Params.DepthFormat);
    Value := DecodeZ16(CompareValue, Params.DepthFormat);
  end;
  if (Params.ZMode and 1 = 0) or ComparePixel(CompareValue, OldDepth, Params.ZMode shr 1 and 7) then
  begin
    // The alpha byte records pending depth updates for guest reads and packed resolves.
    WriteAttachmentColor(Pixel, Address, Previous or $01000000);
    FloatDepth[Address] := $3E800000 + Value;
  end;
end;

[Vulkan11, LocalSize(16, 8, 1)]
procedure Main;
begin
  var X := Integer(GlobalInvocationID.X);
  var Y := Integer(GlobalInvocationID.Y);
  if (X >= Params.Width) or (Y >= Params.Height) then
    Exit;
  var Pixel := Integer2(Params.Left + X, Params.Top + Y);
  var Address := Pixel.Y * EFBWidth + Pixel.X;
  if (Params.Mode = PokeColor) or (Params.Mode = PokeDepth) then
    PokeEFB(Pixel, Address)
  else if Params.Mode >= 2 then
  begin
    var OldColor := ReadAttachmentColor(Pixel, Address);
    if (Params.ColorMask <> 0) or ((Params.Mode <> 2) and (OldColor shr 24 = 0)) then
    begin
      var Color := (OldColor and not Params.ColorMask) or Params.Color;
      if Params.Mode <> 2 then
        Color := Color or $01000000;
      WriteAttachmentColor(Pixel, Address, Color);
    end;
    if Params.Mode = 3 then
      FloatDepth[Address] := $3E800000 + Params.Depth;
  end
  else if Params.Mode = 1 then
  begin
    FloatDepth[Address] := $3E800000 + (Framebuffer[DepthBase + Address] and $FFFFFF);
    WriteAttachmentColor(Pixel, Address, Framebuffer[Address] and $FFFFFF);
  end
  else
  begin
    var Color := ReadAttachmentColor(Pixel, Address);
    Framebuffer[Address] := (Framebuffer[Address] and $FF000000) or (Color and $FFFFFF);
    if Color shr 24 <> 0 then
      Framebuffer[DepthBase + Address] := FloatDepth[Address] - $3E800000;
  end;
end;
