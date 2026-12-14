unit N64.RDP.Texture;

interface

type
  TRDPTextureParams = record
    Rows, RowStart, Mode, MinLevel, MaxLevel: Integer;
    Stride, Combine, LookAhead, DepthOnly: Integer;
    DepthMode, ZBuffer, PrimitiveZ: Integer;
    Blender, ImageStride, Interpolate, LiveFormat: Integer;
    Mux, BlendColour, FogColour, MemoryColour: Cardinal;
    MaterialOffset: Integer;
  end;

  TRDPTileParams = record
    Base, Pitch, Format, Size, Palette, Flags: Integer;
    SL, TL, SH, TH, LimitS, LimitT: Integer;
    ShiftS, ShiftT, MaskS, MaskT: Integer;
  end;

const
  // Input starts with the 4 KiB TMEM image and 64 packed reciprocal ROM
  // entries, two tile descriptors, eight combiner equations and 64 inputs.
  // Each row supplies left, width, destination, initial STW, four pairs
  // of eighth-pixel edges, initial Z, memory offset and packed alpha dither.
  // Four initial shade lanes and a primitive descriptor offset complete
  // the row. Each descriptor holds 12 shade derivatives, 6 STW derivatives,
  // the scan direction, ZX, ZY, delta and its encoded value.
  // Optional Z and image data follow the rows, interleaved by sample.
  RDPTileStart = 1024 + 64;
  RDPLegStart = RDPTileStart + 32;
  RDPSourceStart = RDPLegStart + 8;
  RDPPrimitiveStart = RDPSourceStart + 64;
  // Extra passes can select a different pair of tiles, mux and inputs.
  // Their material blocks follow the primitive descriptors, before rows.
  RDPMaterialStride = RDPPrimitiveStart - RDPTileStart;
  RDPPrimitiveStride = 23;
  RDPTextureStride = 18;
  RDPTextureShader = '''
    var
      [Binding(0, 0)] Output: array of Cardinal;
      [Binding(0, 1), ReadOnly] Input: array of Cardinal;
      [PushConstant] P: record
        Rows, RowStart, Mode, MinLevel, MaxLevel: Integer;
        Stride, Combine, LookAhead, DepthOnly: Integer;
        DepthMode, ZBuffer, PrimitiveZ: Integer;
        Blender, ImageStride, Interpolate, LiveFormat: Integer;
        Mux, BlendColour, FogColour, MemoryColour: Cardinal;
        MaterialOffset: Integer;
      end;

    function Coverage(Row, X: Integer): Integer;
    begin
      var Mask := 0;
      for var Q := 0 to 3 do
      begin
        var Edge := Input[Row + 6 + Q];
        var Lo := Integer(Edge and 65535);
        var Hi := Integer(Edge shr 16);
        if (X < (Lo shr 3)) or (X > (Hi shr 3)) then Continue;
        var M := 10 shr (Q and 1);
        if X = (Lo shr 3) then M := M and (15 shr (((Lo and 7) + 1) shr 1));
        if X = (Hi shr 3) then M := M and (240 shr (((Hi and 7) + 1) shr 1));
        Mask := Mask or (M shl ((Q - 2) and 4));
      end;
      Result := Mask;
    end;

    function DivideST(V: Integer3): Integer2;
    begin
      var S := ArithmeticShiftRight(V.X, 16);
      var T := ArithmeticShiftRight(V.Y, 16);
      if (P.Mode and $80000) = 0 then Exit(Integer2(S, T));
      var W := ArithmeticShiftRight(V.Z, 16);
      if W <= 0 then Exit(Integer2(32767, 32767));
      var Shift := 0;
      while W < 16384 do
      begin
        W := W shl 1;
        Shift := Shift + 1;
      end;
      var Entry := Integer(Input[1024 + ((W and $3FFF) shr 8)]);
      var Scale := (Entry and 65535) + ArithmeticShiftRight(((Entry shr 16) - 1023) * (W and 255), 8);
      S := S * Scale;
      T := T * Scale;
      if Shift = 14 then
        Result := Clamp(Integer2(S, T) * 2, -32768, 32767)
      else Result := Clamp(Integer2(ArithmeticShiftRight(S, 13 - Shift),
        ArithmeticShiftRight(T, 13 - Shift)), -32768, 32767);
    end;

    function Fraction(ST, NX, NY: Integer2): Integer;
    begin
      var D := Max(Abs(NX - ST), Abs(NY - ST));
      var Lod := Max(D.X, D.Y);
      var Magnify := Lod < 32;
      Lod := Max(Lod, P.MinLevel);
      var Level := 0;
      while (Level < 7) and (Lod >= (64 shl Level)) do Level := Level + 1;
      if (P.Mode and $60000) = 0 then
      begin
        if (Level >= P.MaxLevel) or (Lod >= $4000) then Exit(255);
        if Magnify then Exit(0);
      end;
      var F := ((Lod shl 3) shr Level) and 255;
      if Magnify and ((P.Mode and $40000) <> 0) then F := F or 256;
      Result := F;
    end;

    function Coordinate(C, Shift, Lo, Hi, Limit: Integer; Clamped: Boolean): Integer;
    begin
      if Shift <= 10 then C := ArithmeticShiftRight(C, Shift)
      else C := ArithmeticShiftRight(C shl (32 - Shift), 16);
      if Clamped and (C >= Hi * 8) then Exit(Limit * 32);
      C := C - Lo * 8;
      if Clamped then C := Max(C, 0);
      Result := C;
    end;

    function Wrap(C, Limit, Mask: Integer; Clamped, Mirror: Boolean): Integer;
    begin
      if Clamped then C := Clamp(C, 0, Limit);
      if Mask > 0 then
      begin
        var Period := 1 shl Mask;
        if Mirror and ((C and Period) <> 0) then C := not C;
        C := C and (Period - 1);
      end;
      Result := C;
    end;

    function ReadByte(A: Integer): Integer;
    begin
      Result := Integer((Input[A shr 2] shr ((A and 3) * 8)) and 255);
    end;

    function RGBA16(V: Integer): Integer4;
    begin
      var C := Integer3(V shr 11, (V shr 6) and 31, (V shr 1) and 31);
      Result := Integer4((C shl 3) or (C shr 2), (V and 1) * 255);
    end;

    function Tap(D, X, Y, Lane: Integer): Integer4;
    begin
      var Format := Integer(Input[D + 2]);
      var Size := Integer(Input[D + 3]);
      var A := (Integer(Input[D]) + (Y and 255) * Integer(Input[D + 1]) + ((X shl Min(2, Size)) shr 1)) and 4095;
      if (Y and 1) <> 0 then A := A xor 4;
      if (Size = 3) and (Format = 0) then A := A and 2047;
      var V := ReadByte(A);
      if Size = 0 then V := (V shr (4 - (X and 1) * 4)) and 15;
      if (P.Mode and $8000) <> 0 then
      begin
        if Size = 0 then V := V + Integer(Input[D + 4]) * 16;
        if Lane < 0 then Lane := (A shr 1) and 3;
        var PA := 2048 + V * 8 + Lane * 2;
        var H := ReadByte(PA);
        var L := ReadByte(PA + 1);
        if (P.Mode and $4000) = 0 then Exit(RGBA16(H * 256 + L));
        Exit(Integer4(H, H, H, L));
      end;
      if Size >= 2 then
      begin
        var B := ReadByte(A + 1);
        if Format = 0 then
        begin
          if Size = 2 then Exit(RGBA16(V * 256 + B));
          Exit(Integer4(V, B, ReadByte(A + 2048), ReadByte(A + 2049)));
        end;
        if (Format = 3) and (Size = 2) then Exit(Integer4(V, V, V, B));
        Exit(Integer4(V, B, V, B));
      end;
      if Format = 3 then
      begin
        if Size = 0 then
        begin
          var I := ((V and 14) shl 4) or ((V and 14) shl 1) or ((V and 14) shr 2);
          Exit(Integer4(I, I, I, (V and 1) * 255));
        end;
        var H := (V shr 4) * 17;
        Exit(Integer4(H, H, H, (V and 15) * 17));
      end;
      if Size = 0 then
      begin
        if Format = 2 then V := V + Integer(Input[D + 4]) * 16 else V := V * 17;
      end;
      Result := Integer4(V, V, V, V);
    end;

    function Filter(D: Integer; ST: Integer2): Integer4;
    begin
      var Flags := Integer(Input[D + 5]);
      var CS := (Flags and 1) <> 0;
      var CT := (Flags and 2) <> 0;
      var MS := (Flags and 4) <> 0;
      var MT := (Flags and 8) <> 0;
      var S := Coordinate(ST.X, Integer(Input[D + 12]), Integer(Input[D + 6]), Integer(Input[D + 8]), Integer(Input[D + 10]), CS);
      var T := Coordinate(ST.Y, Integer(Input[D + 13]), Integer(Input[D + 7]), Integer(Input[D + 9]), Integer(Input[D + 11]), CT);
      var Interpolate := (P.Mode and $A000) <> 0;
      var Nearest := Interpolate and ((Flags and 16) = 0);
      if Nearest then
      begin
        S := S + 16;
        T := T + 16;
      end;
      var FX := S and 31;
      var FY := T and 31;
      var X := ArithmeticShiftRight(S, 5);
      var Y := ArithmeticShiftRight(T, 5);
      var X0 := Wrap(X, Integer(Input[D + 10]), Integer(Input[D + 14]), CS, MS);
      var Y0 := Wrap(Y, Integer(Input[D + 11]), Integer(Input[D + 15]), CT, MT);
      if Nearest or not Interpolate then Exit(Tap(D, X0, Y0, -1));
      var X1 := X0;
      var Y1 := Y0;
      if (P.Mode and $2000) <> 0 then
      begin
        X1 := Wrap(X + 1, Integer(Input[D + 10]), Integer(Input[D + 14]), CS, MS);
        Y1 := Wrap(Y + 1, Integer(Input[D + 11]), Integer(Input[D + 15]), CT, MT);
      end;
      var Sum: Integer4;
      if ((P.Mode and $1000) <> 0) and (FX = 16) and (FY = 16) then
        Sum := (Tap(D, X0, Y0, 3) + Tap(D, X1, Y0, 2) + Tap(D, X0, Y1, 1) + Tap(D, X1, Y1, 0)) * 8
      else if FX + FY < 32 then
        Sum := Tap(D, X0, Y0, 0) * (32 - FX - FY) + Tap(D, X1, Y0, 1) * FX + Tap(D, X0, Y1, 2) * FY
      else
        Sum := Tap(D, X1, Y1, 0) * (FX + FY - 32) + Tap(D, X0, Y1, 1) * (32 - FX) + Tap(D, X1, Y0, 2) * (32 - FY);
      Result := (Sum + 16) shr 5;
    end;

    function Pack(C: Integer4): Cardinal;
    begin
      Result := (Cardinal(C.X) shl 24) or (Cardinal(C.Y) shl 16) or (Cardinal(C.Z) shl 8) or Cardinal(C.W);
    end;

    function SampleOffset(Mask: Integer): Integer2;
    begin
      // Two-bit packed XOffset and YOffset tables, as in RasterPixel.
      var Expanded := (Mask and 5) or ((Mask and $5A) shl 4) or ((Mask and $A0) shl 8);
      var Rows := 0;
      for var Q := 0 to 3 do
        if (Expanded and ($F000 shr (Q * 4))) <> 0 then Rows := Rows or (1 shl Q);
      var OY := ($12131210 shr (Rows * 2)) and 3;
      var Bits := (Expanded shr ((OY xor 3) * 4)) and 15;
      Result := Integer2(($55AC shr (Bits * 2)) and 3, OY);
    end;

    function VertexShade(Row, X, Mask, Base: Integer): Cardinal;
    begin
      var Pos := SampleOffset(Mask);
      var C := Cardinal(0);
      for var I := 0 to 3 do
      begin
        var V := (Integer(Input[Row + 13 + I]) + X * Integer(Input[Base + I])) shr 14;
        if Mask = 255 then V := V shr 2
        else V := (V * 4 + Pos.X * Integer(Input[Base + 4 + I]) + Pos.Y * Integer(Input[Base + 8 + I])) shr 4;
        C := (C shl 8) or Cardinal(Clamp(((V + 128) and 511) - 128, 0, 255));
      end;
      Result := C;
    end;

    function ZValue(Row, X, Mask, Base: Integer): Integer;
    begin
      if (P.DepthMode and 4) <> 0 then Exit(P.PrimitiveZ);
      var Z := (Integer(Input[Row + 10]) + Integer(Input[Base + 19]) * X) shr 10;
      if Mask = 255 then Z := Z shr 3
      else
      begin
        var Pos := SampleOffset(Mask);
        Z := ArithmeticShiftRight(Z * 4 + Pos.X * ArithmeticShiftRight(Integer(Input[Base + 19]), 10) + Pos.Y * Integer(Input[Base + 20]), 5);
      end;
      if (Z and $60000) = $40000 then Exit($3FFFF);
      if (Z and $60000) = $60000 then Exit(0);
      Result := Z and $3FFFF;
    end;

    function ZBase(Level: Integer): Integer;
    begin
      Result := $40000 - ($40000 shr Level);
    end;

    // Low half is the compressed write. The upper half describes both
    // wrap outcomes, since the blender only knows memory coverage later.
    function DepthTest(Z, Sample, Base, DZCode: Integer): Cardinal;
    begin
      var L := 7;
      while (L > 0) and (Z < ZBase(L)) do L := L - 1;
      var Encoded := (L shl 13) or (((Z - ZBase(L)) shr Max(0, 6 - L)) shl 2) or (DZCode shr 2);
      if (P.DepthMode and 16) = 0 then Exit(Cardinal(Encoded));
      var Old := 0;
      if P.LiveFormat <> 0 then Old := Integer(Output[P.ZBuffer + Sample])
      else Old := Integer(Input[P.ZBuffer + Sample]);
      L := (Old shr 13) and 7;
      var OldZ := (((Old shr 2) and $7FF) shl Max(0, 6 - L)) + ZBase(L);
      var Code := ((Old and 3) shl 2) or (Old shr 16);
      var DZ := 1 shl Code;
      var Coplanar := (L < 3) and (DZ = $8000);
      if Coplanar then DZ := $FFFF
      else if L < 3 then DZ := Max(DZ * 2, 16 shr L);
      var Both := (Integer(Input[Base + 21]) or DZ) and $FFFF;
      var Shift := 0;
      while Both > 1 do
      begin
        Both := Both shr 1;
        Shift := Shift + 1;
      end;
      var Tolerance := 8 shl Shift;
      var Farther := Coplanar or (Z + Tolerance >= OldZ);
      var Nearer := Coplanar or (Z - Tolerance <= OldZ);
      var Front := Z < OldZ;
      var IsMax := OldZ = $3FFFF;
      var Mode := (P.DepthMode shr 10) and 3;
      var Plain := IsMax or Nearer;
      var Wrapped := IsMax or Front;
      if Mode = 2 then Plain := Wrapped
      else if Mode = 3 then
      begin
        Plain := Farther and Nearer and not IsMax;
        Wrapped := Plain;
      end;
      if Plain then Encoded := Encoded or $100000;
      if Wrapped then Encoded := Encoded or $200000;
      if Farther then Encoded := Encoded or $400000;
      if (Mode = 1) and Front and Farther then
        Encoded := Encoded or $800000 or ((((OldZ shr Shift) - (Z shr Shift)) and 15) shl 24);
      Result := Cardinal(Encoded or (Code shl 16));
    end;

    function Source(I: Integer; Combined: Integer4; Tex, Second, Next, Shade: Cardinal; Lod: Integer): Integer;
    begin
      var Slot := I shr 2;
      var Lane := I and 3;
      var Shift := 24 - Lane * 8;
      if Slot = 0 then
      begin
        if Lane = 0 then Exit(Combined.X);
        if Lane = 1 then Exit(Combined.Y);
        if Lane = 2 then Exit(Combined.Z);
        Exit(Combined.W);
      end;
      if Slot = 1 then Exit(Integer((Tex shr Shift) and 255));
      if Slot = 2 then Exit(Integer((Second shr Shift) and 255));
      if Slot = 4 then Exit(Integer((Shade shr Shift) and 255));
      if Slot = 14 then Exit(Integer((Next shr Shift) and 255));
      if Slot = 11 then Exit(Lod);
      Result := Integer(Input[P.MaterialOffset + 1128 + I]);
    end;

    function Extend9(V: Integer): Integer;
    begin
      Result := ((V + 128) and 511) - 128;
    end;

    function Combine(Tex, Second, Next, Shade: Cardinal; Lod: Integer): Cardinal;
    begin
      var First := 1 - ((P.Mode shr 20) and 1);
      var Combined := Integer4(0, 0, 0, 0);
      for var Cycle := First to 1 do
      begin
        var C := Integer4(0, 0, 0, 0);
        for var Lane := 0 to 3 do
        begin
          var Mux := Integer(Input[P.MaterialOffset + 1120 + Cycle * 4 + Lane]);
          var A := Source(Mux and 63, Combined, Tex, Second, Next, Shade, Lod);
          var B := Source((Mux shr 8) and 63, Combined, Tex, Second, Next, Shade, Lod);
          var M := Source((Mux shr 16) and 63, Combined, Tex, Second, Next, Shade, Lod);
          var D := Source((Mux shr 24) and 63, Combined, Tex, Second, Next, Shade, Lod);
          var V := (Extend9(A) - Extend9(B)) * (((M and 511) xor 256) - 256) + Extend9(D) * 256 + 128;
          V := (V shr 8) and 511;
          if Lane = 0 then C.X := V
          else if Lane = 1 then C.Y := V
          else if Lane = 2 then C.Z := V
          else C.W := V;
        end;
        Combined := C;
      end;
      Result := Pack(Clamp(((Combined + 128) and 511) - 128, 0, 255));
    end;

    // The RDP divider keeps a three-bit remainder. Integer division does
    // not reproduce its rounding for partial coverage.
    function DivideBlend(Den, Num: Integer): Integer;
    begin
      var D := (Den shr 2) and 15;
      var N := Num and 2047;
      var Inv := D xor 15;
      var Remain := (Inv + (N shr 8) + 1) and 7;
      var Value := 0;
      for var K := 0 to 7 do
      begin
        var Bit := (N shr (7 - K)) and 1;
        var Temp := D + Remain * 2 + Bit;
        if (Value and (256 shr K)) <> 0 then Temp := Inv + Remain * 2 + Bit + 1;
        Remain := Temp and 7;
        if (Temp and 16) <> 0 then Value := Value or (128 shr K);
      end;
      Result := Value;
    end;

    function BlendSource(Sel: Integer; Colour, Memory: Cardinal): Cardinal;
    begin
      if Sel = 0 then Exit(Colour);
      if Sel = 1 then Exit(Memory);
      if Sel = 2 then Exit(P.BlendColour);
      Result := P.FogColour;
    end;

    function BlendCycle(Cycle, Alpha, ShadeAlpha, ShiftA, ShiftB: Integer; Colour, Memory: Cardinal;
      Wrapped, Enabled, FirstCycle: Boolean): Cardinal;
    begin
      var M := P.Mux shl Cardinal(Cycle * 2);
      var First := BlendSource(Integer(M shr 30), Colour, Memory);
      var Second := BlendSource(Integer((M shr 22) and 3), Colour, Memory);
      if ((P.Mux and 128) <> 0) and not Wrapped then Exit(Second);
      var MA := Integer((M shr 26) and 3);
      var MB := Integer((M shr 18) and 3);
      if not FirstCycle and (not Enabled or ((MA = 0) and (MB = 0) and (Alpha = 255))) then Exit(First);
      var A := Alpha;
      if MA = 1 then A := Integer(P.FogColour and 255)
      else if MA = 2 then A := ShadeAlpha
      else if MA = 3 then A := 0;
      var B := A xor 255;
      if MB = 1 then B := Integer(Memory and 224)
      else if MB = 2 then B := 255
      else if MB = 3 then B := 0;
      A := A shr 3;
      B := B shr 3;
      if MB = 1 then
      begin
        A := (A shr ShiftA) and 60;
        B := (B shr ShiftB) or 3;
      end;
      var RGB := Cardinal(0);
      for var Lane := 1 to 3 do
      begin
        var S := Cardinal(Lane * 8);
        var V := Integer((First shr S) and 255) * A + Integer((Second shr S) and 255) * (B + 1);
        if FirstCycle or ((P.Mux and $4000) <> 0) then V := (V shr 5) and 255
        else V := DivideBlend((A and 60) + (B and 60) + 4, V shr 2);
        RGB := RGB or (Cardinal(V) shl S);
      end;
      Result := RGB;
    end;

    // Return RGB, an accepted bit and the final three coverage bits.
    // Rejected pixels still carry mask/LOD for the ordered host replay.
    function ResolvePixel(Row, X, Mask, Address, DZCode: Integer; Colour, Shade, Z: Cardinal): Cardinal;
    begin
      var Count := 0;
      for var K := 0 to 7 do Count := Count + ((Mask shr K) and 1);
      var A := Integer(Colour and 255);
      if A = 255 then A := 256;
      var Product := (A * Count + 4) shr 3;
      if (P.Mux and $1000) <> 0 then Count := (Product shr 5) and 15;
      var Shift := Cardinal(((Integer(Input[Row]) + X) and 3) * 8);
      var Dither := Integer((Input[Row + 12] shr Shift) and 7);
      var ShadeAlpha := Min(255, Integer(Shade and 255) + Dither);
      if (P.Mux and $2000) <> 0 then
      begin
        if (P.Mux and $1000) <> 0 then A := Min(255, Product)
        else A := Min(255, Count shl 5);
      end
      else A := Min(255, A + Dither);
      if ((P.Mux and 1) <> 0) and (A < Integer(P.BlendColour and 255)) then Exit(Cardinal(0));
      var AA := (P.Mux and 8) <> 0;
      if (AA and (Count = 0)) or (not AA and ((Mask and 128) = 0)) then Exit(Cardinal(0));
      var Memory := P.MemoryColour;
      if P.ImageStride > 0 then
      begin
        if P.LiveFormat <> 0 then Memory := Output[P.ZBuffer + Address + 1]
        else Memory := Input[P.ZBuffer + Address + P.ImageStride - 1];
      end;
      var Old := Integer((Memory shr 5) and 7);
      var Wrapped := ((Old + Count) and 8) <> 0;
      var Enabled := AA and not Wrapped;
      var ShiftA := 0;
      var ShiftB := Clamp(15 - DZCode, 0, 4);
      if (P.DepthMode and 16) <> 0 then
      begin
        var Pass := Cardinal($100000);
        if Wrapped then Pass := Cardinal($200000);
        if (Z and Pass) = 0 then Exit(Cardinal(0));
        if Wrapped and ((Z and $800000) <> 0) then Count := ((Integer((Z shr 24) and 15) * Count) shr 3) and 15;
        Enabled := Enabled and ((Z and $400000) <> 0);
        var DZ := Integer((Z shr 16) and 15);
        ShiftA := Clamp(DZCode - DZ, 0, 4);
        ShiftB := Clamp(DZ - DZCode, 0, 4);
      end;
      Enabled := Enabled or ((P.Mux and $4000) <> 0);
      var C := Colour;
      var Cycle := (P.Mode shr 20) and 1;
      if Cycle = 1 then C := BlendCycle(0, A, ShadeAlpha, ShiftA, ShiftB, C, Memory, Wrapped, Enabled, True);
      C := BlendCycle(Cycle, A, ShadeAlpha, ShiftA, ShiftB, C, Memory, Wrapped, Enabled, False);
      var Mode := (P.Mux shr 8) and 3;
      var Final := 7;
      if Mode = 0 then
      begin
        Final := Count - 1;
        if Enabled then Final := Count + Old;
        if (Final and 8) <> 0 then Final := 7;
      end
      else if Mode = 1 then Final := Count + Old
      else if Mode = 3 then Final := Old;
      Result := (C and $FFFFFF00) or Cardinal(8 or (Final and 7));
    end;

    // Reproduce StorePixel followed by ReadMemoryState. The RGB dither
    // threshold is packed above the alpha dither in each row byte.
    function StoredColour(Row, X: Integer; C: Cardinal): Cardinal;
    begin
      var Shift := Cardinal(((Integer(Input[Row]) + X) and 3) * 8 + 3);
      var Threshold := Integer((Input[Row + 12] shr Shift) and 7);
      var Value := (C and 7) shl 5;
      for var K := 1 to 3 do
      begin
        var V := Integer((C shr Cardinal(K * 8)) and 255);
        if (V and 7) > Threshold then V := Min(255, (V and 248) + 8);
        if P.LiveFormat = 2 then V := V and 248;
        Value := Value or (Cardinal(V) shl Cardinal(K * 8));
      end;
      if P.LiveFormat = 4 then
      begin
        var I := Value shr 24;
        Value := (I shl 24) or (I shl 16) or (I shl 8) or (Value and 224);
      end;
      Result := Value;
    end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var Y := Integer(GlobalInvocationID.Y);
      if Y >= P.Rows then Exit;
      var Row := P.RowStart + Y * 18;
      var X := Integer(GlobalInvocationID.X);
      if X >= Integer(Input[Row + 1]) then Exit;
      var Sample := Integer(Input[Row + 2]) + X;
      var Dest := Sample * P.Stride;
      var Mask := Coverage(Row, Integer(Input[Row]) + X);
      if Mask = 0 then
      begin
        Output[Dest] := 0;
        Exit;
      end;
      var Address := Integer(Input[Row + 11]) + X * Max(1, P.ImageStride);
      var Base := Integer(Input[Row + 17]);
      var DZCode := Integer(Input[Base + 22]);
      var Z := Cardinal(0);
      if P.DepthMode <> 0 then Z := DepthTest(ZValue(Row, X, Mask, Base), Address, Base, DZCode);
      if P.DepthOnly = 1 then
      begin
        if P.Stride = 1 then Output[Dest] := Cardinal(Mask) or (Z shl 8)
        else
        begin
          Output[Dest] := Cardinal(Mask);
          Output[Dest + 1] := Z;
        end;
        Exit;
      end;
      var Lod := 0;
      var Tex := Cardinal(0);
      var Second := Cardinal(0);
      var Next := Cardinal(0);
      if P.DepthOnly = 0 then
      begin
        var DX := Integer3(Integer(Input[Base + 12]), Integer(Input[Base + 13]), Integer(Input[Base + 14]));
        var V := Integer3(Integer(Input[Row + 3]), Integer(Input[Row + 4]), Integer(Input[Row + 5])) + DX * X;
        var ST := DivideST(V);
        var NX := DivideST(V + DX * Integer(Input[Base + 18]));
        var NY := DivideST(V + Integer3(Integer(Input[Base + 15]), Integer(Input[Base + 16]), Integer(Input[Base + 17])));
        Lod := Fraction(ST, NX, NY);
        Tex := Pack(Filter(P.MaterialOffset + 1088, ST));
        if (P.Mode and $100000) <> 0 then Second := Pack(Filter(P.MaterialOffset + 1104, ST));
        if P.LookAhead <> 0 then Next := Pack(Filter(P.MaterialOffset + 1088, NX));
      end;
      Output[Dest] := Cardinal(Mask or (Lod shl 8));
      if P.Combine <> 0 then
      begin
        var Shade := Cardinal(0);
        if P.Interpolate <> 0 then Shade := VertexShade(Row, X, Mask, Base);
        var Colour := Combine(Tex, Second, Next, Shade, Lod);
        if P.Blender <> 0 then
        begin
          // Mask (8), LOD (9) and the low 15 Z bits share word zero.
          // The top Z bit fits above coverage and accept in word one.
          Output[Dest] := Cardinal(Mask or (Lod shl 8)) or (Z shl 17);
          var Resolved := ResolvePixel(Row, X, Mask, Address, DZCode, Colour, Shade, Z);
          Output[Dest + 1] := Resolved or ((Z shr 11) and 16);
          if (P.LiveFormat <> 0) and ((Resolved and 8) <> 0) then
          begin
            // The low two DZ bits live in hidden RDRAM, above the Z word here.
            Output[P.ZBuffer + Address] := (Z and $FFFF) or (Cardinal(DZCode and 3) shl 16);
            if P.ImageStride > 0 then Output[P.ZBuffer + Address + 1] := StoredColour(Row, X, Resolved);
          end;
          Exit;
        end;
        Output[Dest + 1] := Colour;
      end
      else
      begin
        Output[Dest + 1] := Tex;
        if (P.Mode and $100000) <> 0 then Output[Dest + 2] := Second;
        if P.LookAhead <> 0 then Output[Dest + 2 + ((P.Mode shr 20) and 1)] := Next;
      end;
      if P.DepthMode <> 0 then
        Output[Dest + P.Stride - 1] := Z;
    end;
    ''';

implementation

end.
