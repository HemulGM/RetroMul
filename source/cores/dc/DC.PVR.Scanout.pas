unit DC.PVR.Scanout;

interface

type
  TPVRISPParams = record
    Tiles, Triangles, Continuations: Integer;
    Background: Single;
    BackgroundColor, VertexFog, TableFog: Cardinal;
    PunchAlpha: Integer;
  end;

  TPVRScanParams = record
    Width, Height, OutWidth, OutHeight, PadX, PadY, Pitch: Integer;
    Depth, Concat, Border, DoubleX, DoubleY, Rotate: Cardinal;
  end;

const
  // One 32x32 tile per horizontal slice. Each sample walks the opaque
  // list in submission order, retaining the tag independently of Z writes.
  PVRISPShader = '''
    type
      TDepthList = array[0..15] of Single;
      TTagList = array[0..15] of Integer;
    var
      [Binding(0, 0), Aliased, WriteOnly] Output: array of Single;
      [Binding(0, 1), Aliased, ReadOnly] Input: array of Single;
      [Binding(0, 2), Aliased, ReadOnly] Words: array of Cardinal;
      [Binding(0, 3), Aliased, WriteOnly] Colours: array of Cardinal;
      [PushConstant] P: record
        Tiles, Triangles, Continuations: Integer;
        Background: Single;
        BackgroundColor, VertexFog, TableFog: Cardinal;
        PunchAlpha: Integer;
      end;

    function Unpack(V: Cardinal): Integer4;
    begin
      Result := Integer4(Integer((V shr 16) and 255), Integer((V shr 8) and 255),
        Integer(V and 255), Integer(V shr 24));
    end;

    function Wrap(C, Size: Integer; ClampEdge, Flip: Boolean): Integer;
    begin
      if ClampEdge then Exit(Clamp(C, 0, Size - 1));
      var Period := Size;
      if Flip then Period := Size * 2;
      var V := C mod Period;
      if V < 0 then V := V + Period;
      if V >= Size then V := Period - 1 - V;
      Result := V;
    end;

    function SampleTexture(D: Integer; U, V: Single; TSP: Cardinal): Integer4;
    begin
      var Base := Integer(Input[D + 2]);
      var W := Integer(Input[D + 3]);
      var H := Integer(Input[D + 4]);
      var X := U * Single(W);
      var Y := V * Single(H);
      var CU := (TSP and $10000) <> 0;
      var CV := (TSP and $8000) <> 0;
      var FU := (TSP and $40000) <> 0;
      var FV := (TSP and $20000) <> 0;
      if (TSP and $6000) = 0 then
        Exit(Unpack(Words[Base + Wrap(Floor(Y), H, CV, FV) * W + Wrap(Floor(X), W, CU, FU)]));
      var NX := Integer(RoundEven((X - 0.5) * 256.0));
      var NY := Integer(RoundEven((Y - 0.5) * 256.0));
      var X0 := ArithmeticShiftRight(NX, 8);
      var Y0 := ArithmeticShiftRight(NY, 8);
      var FX := NX and 255;
      var FY := NY and 255;
      var XA := Wrap(X0, W, CU, FU);
      var XB := Wrap(X0 + 1, W, CU, FU);
      var YA := Base + Wrap(Y0, H, CV, FV) * W;
      var YB := Base + Wrap(Y0 + 1, H, CV, FV) * W;
      var A := Unpack(Words[YA + XA]) * (256 - FX) + Unpack(Words[YA + XB]) * FX;
      var B := Unpack(Words[YB + XA]) * (256 - FX) + Unpack(Words[YB + XB]) * FX;
      Result := (A * (256 - FY) + B * FY + 32768) shr 16;
    end;

    // Division may differ by a few ulps between the host and the GPU.
    // Leave the ISP tag intact near a rounding boundary for CPU shading.
    function Uncertain(X, Epsilon: Single): Boolean;
    begin
      Result := Abs(X - Single(Floor(X)) - 0.5) <= Epsilon;
    end;

    function VertexColour(D: Integer; Weights: Single3): Integer4;
    begin
      var A := Single4(Unpack(Words[D]));
      var B := Single4(Unpack(Words[D + 5]));
      var C := Single4(Unpack(Words[D + 10]));
      var V := Clamp(A * Weights.X + B * Weights.Y + C * Weights.Z, 0.0, 255.0);
      if Uncertain(V.X, 0.0002) or Uncertain(V.Y, 0.0002) or Uncertain(V.Z, 0.0002) or
        Uncertain(V.W, 0.0002) then Exit(Integer4(-1, -1, -1, -1));
      Result := Integer4(Integer(RoundEven(V.X)), Integer(RoundEven(V.Y)),
        Integer(RoundEven(V.Z)), Integer(RoundEven(V.W)));
    end;

    function Shade(T, D: Integer; PX, PY: Single; out Z: Single): Integer4;
    begin
      var W0 := (Input[T] * PX + Input[T + 3] * PY + Input[T + 6]) * Input[D];
      var W1 := (Input[T + 1] * PX + Input[T + 4] * PY + Input[T + 7]) * Input[D];
      var W := Single3(W0, W1, 1.0 - W0 - W1);
      var ZV := Single3(Input[D + 5], Input[D + 10], Input[D + 15]);
      var Q := W * ZV;
      Z := Q.X + Q.Y + Q.Z;
      if (Z <> 0.0) and (ZV.X > 0.0) and (ZV.Y > 0.0) and (ZV.Z > 0.0) then W := Q / Z;
      if not ((Abs(W.X) < 16.0) and (Abs(W.Y) < 16.0) and (Abs(W.Z) < 16.0)) then Exit(Integer4(-1, -1, -1, -1));
      var TSP := Words[D + 1];
      var Gouraud := (TSP and $80000000) <> 0;
      var C := Unpack(Words[D + 18]);
      if Gouraud then C := VertexColour(D + 8, W);
      if C.X < 0 then Exit(Integer4(-1, -1, -1, -1));
      if (TSP and $100000) = 0 then C.A := 255;
      if Input[D + 2] > 0.0 then
      begin
        var U := Input[D + 6] * W.X + Input[D + 11] * W.Y + Input[D + 16] * W.Z;
        var V := Input[D + 7] * W.X + Input[D + 12] * W.Y + Input[D + 17] * W.Z;
        if not ((Abs(U * Input[D + 3]) < 8000000.0) and (Abs(V * Input[D + 4]) < 8000000.0)) then Exit(Integer4(-1, -1, -1, -1));
        var X := U * Input[D + 3];
        var Y := V * Input[D + 4];
        var EX := (Abs(Input[D + 6] * W.X) + Abs(Input[D + 11] * W.Y) + Abs(Input[D + 16] * W.Z)) * Input[D + 3];
        var EY := (Abs(Input[D + 7] * W.X) + Abs(Input[D + 12] * W.Y) + Abs(Input[D + 17] * W.Z)) * Input[D + 4];
        if (TSP and $6000) = 0 then
        begin
          if Uncertain(X + 0.5, (EX + 1.0) * 0.000001) or Uncertain(Y + 0.5, (EY + 1.0) * 0.000001) then Exit(Integer4(-1, -1, -1, -1));
        end
        else if Uncertain(X * 256.0, (EX + 1.0) * 0.0002) or Uncertain(Y * 256.0, (EY + 1.0) * 0.0002) then Exit(Integer4(-1, -1, -1, -1));
        var Tex := SampleTexture(D, U, V, TSP);
        if (TSP and $80000) <> 0 then Tex.A := 255;
        var Mode := (TSP shr 6) and 3;
        if Mode = 0 then C := Tex
        else if Mode = 2 then
          C := Integer4((Tex.RGB * Tex.A + C.RGB * (255 - Tex.A) + 127) div 255, C.A)
        else
        begin
          C := (C * Tex + 127) div 255;
          if Mode = 1 then C.A := Tex.A;
        end;
        if (TSP and $40000000) <> 0 then
        begin
          var Offset := Unpack(Words[D + 19]);
          if Gouraud then Offset := VertexColour(D + 9, W);
          if Offset.X < 0 then Exit(Integer4(-1, -1, -1, -1));
          C := Integer4(Clamp(C.RGB + Offset.RGB, 0, 255), C.A);
        end;
      end;
      Result := C;
    end;

    function Pack(C: Integer4): Cardinal;
    begin
      Result := (Cardinal(C.A) shl 24) or (Cardinal(C.R) shl 16) or
        (Cardinal(C.G) shl 8) or Cardinal(C.B);
    end;

    function FinalShade(T, D: Integer; PX, PY: Single): Integer4;
    begin
      var Mode := (Words[D + 1] shr 22) and 3;
      if Mode = 3 then Exit(Unpack(P.TableFog));
      var Z: Single;
      var C := Shade(T, D, PX, PY, Z);
      if C.X < 0 then Exit(C);
      if (Mode = 1) or (Mode = 0) then
      begin
        var Fog := Unpack(P.TableFog);
        if Mode = 1 then Fog := Integer4(Unpack(P.VertexFog).RGB, Integer(Words[D + 19] shr 24));
        if Fog.A > 0 then C := Integer4(C.RGB + ((Fog.RGB - C.RGB) * Fog.A + 127) div 255, C.A);
      end;
      Result := C;
    end;

    // An edge too close to zero can change sign with x87 extended
    // intermediates. Defer that sample's complete depth walk to the host.
    function EdgeTest(T, Edge: Integer; X, Y: Single): Integer;
    begin
      var A := Input[T + Edge];
      var B := Input[T + Edge + 3];
      var E := A * X + B * Y + Input[T + Edge + 6];
      if Abs(E) <= (Abs(A * X) + Abs(B * Y) + Abs(Input[T + Edge + 6])) * 0.0000005 then Exit(0);
      if E < 0.0 then Exit(-1);
      Result := 1;
    end;

    // The host may keep extended intermediates when adding the X slope.
    // A flat plane is exact. Replay comparisons whose rounding intervals
    // overlap, including ties in the translucent sort.
    function DepthError(T: Integer; X, Y: Single): Single;
    begin
      if (Input[T + 9] = 0.0) and (Input[T + 10] = 0.0) then Exit(0.0);
      Result := (Abs(Input[T + 11]) + Abs(Input[T + 9] * (X - Input[T + 12])) +
        Abs(Input[T + 10] * (Y - Input[T + 13]))) * 0.0000005;
    end;

    function DepthPass(Mode: Integer; Z, Stored: Single): Boolean;
    begin
      if Mode = 1 then Exit(Z < Stored);
      if Mode = 2 then Exit(Z = Stored);
      if Mode = 3 then Exit(Z <= Stored);
      if Mode = 4 then Exit(Z > Stored);
      if Mode = 5 then Exit(Z <> Stored);
      if Mode = 6 then Exit(Z >= Stored);
      Result := Mode = 7;
    end;

    function Factor(Op: Integer; Src, Dst, Other: Integer4): Integer4;
    begin
      if Op = 2 then Exit(Other);
      if Op = 3 then Exit(255 - Other);
      var V := 0;
      if Op = 1 then V := 255
      else if Op = 4 then V := Src.A
      else if Op = 5 then V := 255 - Src.A
      else if Op = 6 then V := Dst.A
      else if Op = 7 then V := 255 - Dst.A;
      Result := Integer4(V, V, V, V);
    end;

    function Layer(T: Integer; PX, PY: Single; Dst: Integer4): Integer4;
    begin
      var D := Integer(Input[T + 19]);
      if D = 0 then Exit(Integer4(-1, -1, -1, -1));
      var Src := FinalShade(T, D, PX, PY);
      if Src.X < 0 then Exit(Src);
      var TSP := Words[D + 20];
      var FS := Factor(Integer(TSP shr 29), Src, Dst, Dst);
      var FD := Factor(Integer((TSP shr 26) and 7), Src, Dst, Src);
      Result := Clamp((Src * FS + Dst * FD + 127) div 255, 0, 255);
    end;

    function Composite(Start, Count: Integer; PX, PY: Single; var Depth, StoredError: Single; Colour: Integer4): Integer4;
    begin
      var ZList := Default(TDepthList);
      var Errors := Default(TDepthList);
      var Tags := Default(TTagList);
      var Layers := 0;
      var Presort := Count < 0;
      var Limit := Abs(Count) - 1;
      for var K := 0 to Limit - 1 do
      begin
        var T := P.Triangles + Integer(Input[Start + K]) * 20;
        if (PX < Input[T + 14]) or (PY < Input[T + 15]) or
          (PX > Input[T + 16]) or (PY > Input[T + 17]) then Continue;
        var Side := Min(EdgeTest(T, 0, PX, PY), Min(EdgeTest(T, 1, PX, PY), EdgeTest(T, 2, PX, PY)));
        if Side < 0 then Continue;
        if Side = 0 then Exit(Integer4(-1, -1, -1, -1));
        var Z := Input[T + 11] + Input[T + 9] * (PX - Input[T + 12]) +
          Input[T + 10] * (PY - Input[T + 13]);
        var Flags := Integer(Input[T + 18]);
        var E := DepthError(T, PX, PY);
        if (not Presort or (((Flags and 7) > 0) and ((Flags and 7) < 7))) and
          (E + StoredError > 0.0) and (Abs(Z - Depth) <= E + StoredError) then
          Exit(Integer4(-1, -1, -1, -1));
        if Presort then
        begin
          if not DepthPass(Flags and 7, Z, Depth) then Continue;
          if (Flags and 8) = 0 then
          begin
            Depth := Z;
            StoredError := E;
          end;
          Colour := Layer(T, PX, PY, Colour);
          if Colour.X < 0 then Exit(Colour);
        end
        else if (Z >= Depth) and (Z >= -1.0E30) then
        begin
          // Stable insertion keeps submission order for equal depths.
          if Layers >= 16 then Exit(Integer4(-1, -1, -1, -1));
          var J := Layers;
          while J > 0 do
          begin
            var Tolerance := Errors[J - 1] + E;
            if (Tolerance > 0.0) and (Abs(ZList[J - 1] - Z) <= Tolerance) then
              Exit(Integer4(-1, -1, -1, -1));
            if ZList[J - 1] <= Z then Break;
            Errors[J] := Errors[J - 1];
            ZList[J] := ZList[J - 1];
            Tags[J] := Tags[J - 1];
            J := J - 1;
          end;
          Errors[J] := E;
          ZList[J] := Z;
          Tags[J] := T;
          Layers := Layers + 1;
        end;
      end;
      for var J := 0 to Layers - 1 do
      begin
        Colour := Layer(Tags[J], PX, PY, Colour);
        if Colour.X < 0 then Exit(Colour);
      end;
      Result := Colour;
    end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := Integer(GlobalInvocationID.X);
      var Y := Integer(GlobalInvocationID.Y);
      var Tile := Y shr 5;
      if (X >= 32) or (Tile >= P.Tiles) then Exit;
      var PX := Input[Tile * 6] + Single(X) + 0.5;
      var PY := Input[Tile * 6 + 1] + Single(Y and 31) + 0.5;
      var Start := Integer(Input[Tile * 6 + 2]);
      var Count := Integer(Input[Tile * 6 + 3]);
      var Tag := -1.0;
      var Depth := P.Background;
      var StoredError := 0.0;
      var I := Integer(Input[Tile * 6 + 5]) + (Y and 31) * 32 + X;
      var Layers := Integer(Input[Tile * 6 + 4]);
      var Link := Integer(Input[P.Continuations + Tile]);
      var Colour := Unpack(P.BackgroundColor);
      // Each invocation owns one pixel across consecutive no_writeout passes.
      // Keep colour, Z, uncertainty and opaque tag live until the last pass.
      for var PassIndex := 0 to 15 do
      begin
        var Fresh := False;
        for var K := 0 to Count - 1 do
        begin
          var Index := Input[Start + K];
          var T := P.Triangles + Integer(Index) * 20;
          if (PX < Input[T + 14]) or (PY < Input[T + 15]) or
            (PX > Input[T + 16]) or (PY > Input[T + 17]) then Continue;
          var Side := Min(EdgeTest(T, 0, PX, PY), Min(EdgeTest(T, 1, PX, PY), EdgeTest(T, 2, PX, PY)));
          if Side < 0 then Continue;
          if Side = 0 then
          begin
            Tag := 131072.0;
            Break;
          end;
          var Z := Input[T + 11] + Input[T + 9] * (PX - Input[T + 12]) +
            Input[T + 10] * (PY - Input[T + 13]);
          var Flags := Integer(Input[T + 18]);
          var Mode := Flags and 7;
          var E := DepthError(T, PX, PY);
          if (Mode > 0) and (Mode < 7) and (E + StoredError > 0.0) and
            (Abs(Z - Depth) <= E + StoredError) then
          begin
            Tag := 131072.0;
            Break;
          end;
          if DepthPass(Mode, Z, Depth) or ((Tag < 0.0) and (Mode = 4) and (Z = Depth)) then
          begin
            // Test alpha before touching either the opaque tag or Z.
            if (Flags and 16) <> 0 then
            begin
              var Desc := Integer(Input[T + 19]);
              if Desc = 0 then
              begin
                Tag := 131072.0;
                Break;
              end;
              var Candidate := FinalShade(T, Desc, PX, PY);
              if Candidate.X < 0 then
              begin
                Tag := 131072.0;
                Break;
              end;
              if Candidate.A < P.PunchAlpha then Continue;
            end;
            Tag := Index;
            Fresh := True;
            if (Flags and 8) = 0 then
            begin
              Depth := Z;
              StoredError := E;
            end;
          end;
        end;
        if Layers = 0 then Break;
        if Tag = 131072.0 then
        begin
          Colours[I] := $0157CDEF;
          Exit;
        end;
        if Fresh then
        begin
          var T := P.Triangles + Integer(Tag) * 20;
          var D := Integer(Input[T + 19]);
          if D = 0 then
          begin
            Colours[I] := $0157CDEF;
            Exit;
          end;
          Colour := FinalShade(T, D, PX, PY);
        end;
        if (Colour.X >= 0) and (Abs(Layers) > 1) then
          Colour := Composite(Start + Count, Layers, PX, PY, Depth, StoredError, Colour);
        if Colour.X < 0 then
        begin
          Colours[I] := $0157CDEF;
          Exit;
        end;
        if Link = 0 then
        begin
          Colours[I] := Pack(Colour);
          Exit;
        end;
        if Link < 0 then
        begin
          Link := -Link;
          Tag := -1.0;
          Depth := P.Background;
          StoredError := 0.0;
          Colour := Unpack(P.BackgroundColor);
        end;
        Start := Integer(Input[Link]);
        Count := Integer(Input[Link + 1]);
        Layers := Integer(Input[Link + 2]);
        Link := Integer(Input[Link + 3]);
      end;
      Output[I] := Tag;
      Output[I + 1024] := Depth;
      if (Tag >= 0.0) and (Tag < 131072.0) then
      begin
        var T := P.Triangles + Integer(Tag) * 20;
        var D := Integer(Input[T + 19]);
        if (D = 0) or ((Integer(Input[T + 18]) and 32) <> 0) then Exit;
        var C := FinalShade(T, D, PX, PY);
        if C.X < 0 then Exit;
        Output[I] := -2.0 - Tag;
        Colours[I + 2048] := Pack(C);
      end;
    end;
    ''';
  PVRScanShader = '''
    var
      [Binding(0, 0), WriteOnly] Output: array of Cardinal;
      [Binding(0, 1), ReadOnly] Input: array of Cardinal;
      [PushConstant] P: record
        Width, Height, OutWidth, OutHeight, PadX, PadY, Pitch: Integer;
        Depth, Concat, Border, DoubleX, DoubleY, Rotate: Cardinal;
      end;

    function Fetch(A: Integer): Cardinal;
    begin
      Result := (Input[A shr 2] shr Cardinal((A and 3) * 8)) and 255;
    end;

    function Colour(X, Y: Integer): Cardinal;
    begin
      if (X < 0) or (Y < 0) or (X >= P.Width) or (Y >= P.Height) then Exit(P.Border);
      var SX := X shr P.DoubleX;
      var Base := (Y shr P.DoubleY) * P.Pitch;
      if P.Depth = 3 then Exit($FF000000 or Input[(Base shr 2) + SX]);
      if P.Depth = 2 then
      begin
        var A := Base + SX * 3;
        Exit($FF000000 or Fetch(A) or (Fetch(A + 1) shl 8) or (Fetch(A + 2) shl 16));
      end;
      var V := Input[(Base shr 2) + (SX shr 1)] shr Cardinal((SX and 1) * 16);
      var B := ((V and 31) shl 3) or P.Concat;
      var G := (((V shr 5) and 31) shl 3) or P.Concat;
      var R := (((V shr 10) and 31) shl 3) or P.Concat;
      if P.Depth = 1 then
      begin
        G := (((V shr 5) and 63) shl 2) or (P.Concat shr 1);
        R := (((V shr 11) and 31) shl 3) or P.Concat;
      end;
      Result := $FF000000 or (R shl 16) or (G shl 8) or B;
    end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := Integer(GlobalInvocationID.X);
      var Y := Integer(GlobalInvocationID.Y);
      if (X >= P.OutWidth) or (Y >= P.OutHeight) then Exit;
      var I := Y * P.OutWidth + X;
      if P.Rotate <> 0 then
        Output[I] := Colour(P.OutHeight - 1 - Y - P.PadX, X - P.PadY)
      else
        Output[I] := Colour(X - P.PadX, Y - P.PadY);
    end;
    ''';

implementation

end.

