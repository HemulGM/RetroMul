unit RM.ShaderPixel;

// Source interface shared by Pascal pixel functions and the GLSL frontend.
interface

const
  PixelBuffers = '''
    var
      [Binding(0,0), ReadOnly] Atlas: array of Cardinal;
      [Binding(0,1), WriteOnly] Output: array of Cardinal;
    ''';
  PixelParameters = '[Binding(0,2), ReadOnly] UserParams: array of Single;';
  PixelCoordinates = '''
      [PushConstant] P: record
        Base, Stride, Width, Height, OutWidth, OutHeight, Mode, Linear: Integer;
        Lines, Curve, Mask, Glow, Grid, Weight, InverseGamma, Saturation, Temperature: Single;
      end;

    function TexelSize: Single2;
    begin
      Result := 1.0 / Single2(P.Width, P.Height);
    end;

    function PixelCoord: Single2;
    begin
      Result := (Single2(GlobalInvocationID.XY) + 0.5) / Single2(P.OutWidth, P.OutHeight);
    end;

    ''';
  PixelSampling = '''
    function FetchPixel(X,Y: Integer): Single4;
    begin
      var C := Atlas[P.Base + Clamp(Y,0,P.Height-1)*P.Stride + Clamp(X,0,P.Width-1)];
      Result := Single4(Single((C shr 16) and 255), Single((C shr 8) and 255),
        Single(C and 255), Single(C shr 24)) / 255.0;
    end;

    function SampleImage(UV: Single2; Linear: Integer): Single4;
    begin
      var T := Clamp(UV,0.0,1.0) * Single2(P.Width,P.Height);
      if Linear = 0 then Exit(FetchPixel(Integer(T.X),Integer(T.Y)));
      T := T - 0.5;
      var X := Floor(T.X);
      var Y := Floor(T.Y);
      var F := T - FloorFloat(T);
      var A := FetchPixel(X,Y);
      var B := FetchPixel(X,Y+1);
      A := A + (FetchPixel(X+1,Y) - A) * F.X;
      B := B + (FetchPixel(X+1,Y+1) - B) * F.X;
      Result := A + (B-A)*F.Y;
    end;
    ''';
  PixelHelpers = PixelCoordinates + #10 + PixelSampling + #10 + '''
    function SamplePixel(UV: Single2): Single4;
    begin
      Result := SampleImage(UV, P.Linear);
    end;
    ''';
  PixelPrelude = PixelBuffers + #10 + PixelHelpers;
  PixelCorrection = '''
    // PasToSPIRV supplies Log2 and Ldexp. Expand exp only on half a binary octave.
    function GammaChannel(V: Single): Single;
    begin
      if V <= 0.0 then Exit(0.0);
      if V >= 1.0 then Exit(1.0);
      if P.InverseGamma = 1.0 then Exit(V);
      var L := Log2(V) * P.InverseGamma;
      var E := Floor(L + 0.5);
      var T := (L - Single(E)) * 0.693147181;
      Result := Ldexp(1.0 + T * (1.0 + T * (0.5 + T * (0.166666667 +
        T * (0.041666667 + T * (0.008333333 + T * 0.001388889))))), E);
    end;

    function Correct(C: Single4): Single3;
    begin
      if C.A <= 0.0 then Exit(Single3(0.0, 0.0, 0.0));
      var RGB := C.RGB / C.A;
      var L := Dot(RGB, Single3(0.2126, 0.7152, 0.0722));
      var Grey := Single3(L, L, L);
      RGB := Grey + (RGB - Grey) * P.Saturation;
      var T := 0.2 * P.Temperature;
      Result := Single3(GammaChannel(RGB.R * (1.0 + T)), GammaChannel(RGB.G),
        GammaChannel(RGB.B * (1.0 - T))) * C.A;
    end;
    ''';
  PixelMain = '''
    [Vulkan11, LocalSize(8,8,1)]
    procedure Main;
    begin
      var X := Integer(GlobalInvocationID.X);
      var Y := Integer(GlobalInvocationID.Y);
      if (X >= P.OutWidth) or (Y >= P.OutHeight) then Exit;
      var C := Shade(PixelCoord());
      C := Single4(Correct(C), C.A);
      var V := Cardinal4(RoundFloat(Clamp(C,0.0,1.0)*255.0));
      Output[Y*P.OutWidth+X] := (V.A shl 24) or (V.R shl 16) or (V.G shl 8) or V.B;
    end;
    ''';

function CompilePixelSource(const Source, Name: string): TArray<Cardinal>;

implementation

uses
  System.SysUtils, PTS.Component, PTS.Diagnostics;

function CompilePixelSource(const Source, Name: string): TArray<Cardinal>;
begin
  var Compiler := TShaderCompilerComponent.Create(nil);
  try
    Compiler.SourceName := Name;
    Compiler.EntryPointName := 'main';
    Compiler.Optimize := True;
    try
      var Bytes := Compiler.Compile(Source).SPIRV;
      if (Length(Bytes) < 20) or (Length(Bytes) mod SizeOf(Cardinal) <> 0) then
        raise EInvalidOpException.Create('Invalid SPIR-V for bitmap post-processing');
      SetLength(Result, Length(Bytes) div SizeOf(Cardinal));
      Move(Bytes[0], Result[0], Length(Bytes));
    except
      on E: EShaderError do
        raise EInvalidOpException.CreateFmt('%s(%d,%d) %s', [Name, E.Position.Line, E.Position.Column, E.Message]);
    end;
  finally
    Compiler.Free;
  end;
end;

end.

