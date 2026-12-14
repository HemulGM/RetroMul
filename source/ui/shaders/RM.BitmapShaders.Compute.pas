unit RM.BitmapShaders.Compute;

interface

function BitmapShaderCode: TArray<Cardinal>;

implementation

uses
  RM.ShaderPixel;

// The same pixel centres, premultiplied BGRA8 and controls as RM.BitmapShaders.hlsl.
// Each region samples the original atlas. History is local to one display.
const
  Source = '''
    var
      [Binding(0, 0), ReadOnly] Atlas: array of Cardinal;
      [Binding(0, 1)] History: array of Cardinal;
      [Binding(0, 2), WriteOnly] Output: array of Cardinal;
      [PushConstant] P: record
        Base, Stride, Width, Height, OutWidth, OutHeight, Mode, Pass: Integer;
        Lines, Curve, Mask, Glow, Grid, Weight, InverseGamma, Saturation, Temperature: Single;
      end;

    function Decode(C: Cardinal): Single4;
    begin
      Result := Single4(Single((C shr 16) and 255), Single((C shr 8) and 255),
        Single(C and 255), Single(C shr 24));
    end;

    function Encode(C: Single4): Cardinal;
    begin
      var V := Cardinal4(RoundFloat(C));
      Result := (V.A shl 24) or (V.R shl 16) or (V.G shl 8) or V.B;
    end;

    // cos(pi * fraction)^2, with the cosine series restricted to [-pi/2, pi/2].
    function Wave(V: Single): Single;
    begin
      var T := (V - FloorFloat(V + 0.5)) * 3.141592654;
      var Q := T * T;
      var C := 1.0 + Q * (-0.5 + Q * (0.041666667 + Q * (-0.001388889 +
        Q * (0.000024801587 - Q * 0.000000275573))));
      Result := C * C;
    end;

    ''' + #10 + PixelSampling + #10 + PixelCorrection + #10 + '''

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := Integer(GlobalInvocationID.X);
      var Y := Integer(GlobalInvocationID.Y);
      if (P.Mode = 3) and (P.Pass = 1) then
      begin
        if (X >= P.Width) or (Y >= P.Height) then Exit;
        var I := Y * P.Width + X;
        var Current := Atlas[P.Base + Y * P.Stride + X];
        if P.Weight > 0.0 then
        begin
          var A := Decode(Current);
          Current := Encode(A + (Decode(History[I]) - A) * P.Weight);
        end;
        History[I] := Current;
        Exit;
      end;

      if (X >= P.OutWidth) or (Y >= P.OutHeight) then Exit;
      var Index := Y * P.OutWidth + X;
      var U := (Single(X) + 0.5) / Single(P.OutWidth);
      var V := (Single(Y) + 0.5) / Single(P.OutHeight);
      if P.Mode = 0 then
      begin
        Output[Index] := Encode(SampleImage(Single2(U,V), P.Pass) * 255.0);
        Exit;
      end;
      var PX := U * 2.0 - 1.0;
      var PY := V * 2.0 - 1.0;
      if P.Mode = 2 then
      begin
        U := 0.5 + 0.5 * PX * (1.0 + P.Curve * PY * PY);
        V := 0.5 + 0.5 * PY * (1.0 + P.Curve * PX * PX);
        if (U < 0.0) or (V < 0.0) or (U > 1.0) or (V > 1.0) then
        begin
          Output[Index] := $FF000000;
          Exit;
        end;
      end;
      var SX := U * Single(P.Width);
      var SY := V * Single(P.Height);
      var Col := Min(Integer(SX), P.Width - 1);
      var Row := Min(Integer(SY), P.Height - 1);
      var Offset := P.Base + Row * P.Stride + Col;
      var Pixel: Cardinal;
      if P.Pass = 2 then Pixel := History[Row * P.Width + Col]
      else Pixel := Atlas[Offset];
      var Color := Decode(Pixel);
      var RGB := Color.RGB;
      var VisibleY := Clamp(Single(P.OutHeight) / Single(P.Height) - 1.0, 0.0, 1.0);
      if P.Mode = 4 then
        RGB := Correct(Color)
      else if P.Mode = 3 then
      begin
        var VisibleX := Clamp(Single(P.OutWidth) / Single(P.Width) - 1.0, 0.0, 1.0);
        RGB := RGB * (1.0 - 0.6 * P.Grid * Max(Wave(SX) * VisibleX, Wave(SY) * VisibleY));
      end
      else
      begin
        if P.Mode = 2 then
        begin
          var Left := Decode(Atlas[Offset - Min(Col, 1)]);
          var Right := Decode(Atlas[Offset + Min(P.Width - 1 - Col, 1)]);
          RGB := RGB + (Left.RGB + Right.RGB - RGB * 2.0) * (0.25 * P.Glow);
          var Shade := 1.0 - P.Mask * 0.28;
          var Grille := Single3(Shade, Shade, Shade);
          if X mod 3 = 0 then Grille.R := 1.0
          else if X mod 3 = 1 then Grille.G := 1.0
          else Grille.B := 1.0;
          RGB := RGB * Grille * (1.0 - 0.18 * (PX * PX * PX * PX + PY * PY * PY * PY));
        end;
        RGB := RGB * (1.0 - P.Lines * VisibleY * Wave(SY));
      end;
      Output[Index] := Encode(Single4(RGB.R, RGB.G, RGB.B, Color.A));
    end;
    ''';

var
  Code: TArray<Cardinal>;

// Called on the presentation thread only. Reuse SPIR-V across sessions.
function BitmapShaderCode: TArray<Cardinal>;
begin
  if Length(Code) = 0 then
    Code := CompilePixelSource(Source, 'BitmapShaders.pasm');
  Result := Code;
end;

end.
