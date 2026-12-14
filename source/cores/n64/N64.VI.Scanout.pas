unit N64.VI.Scanout;

interface

uses
  Core.Emulation.Types;

type
  TVIScanParams = record
    Width, Height, Left, Top, First, Last, Rows, Field: Integer;
    XStart, YStart, DX, DY, Stride, Origin, Count, Hidden, Restore: Integer;
    Status, Seed: Cardinal;
  end;

const
  VIScanShader = '''
    var
      [Binding(0, 0), WriteOnly] Output: array of Cardinal;
      [Binding(0, 1), ReadOnly] Input: array of Cardinal;
      [PushConstant] P: record
        Width, Height, Left, Top, First, Last, Rows, Field: Integer;
        XStart, YStart, DX, DY, Stride, Origin, Count, Hidden, Restore: Integer;
        Status, Seed: Cardinal;
      end;

    function Fetch(A: Integer): Integer;
    begin
      Result := Integer((Input[A shr 2] shr Cardinal((A and 3) * 8)) and 255);
    end;

    // Big-endian RDRAM followed by one hidden-coverage byte per halfword.
    function Raw(I: Integer): Integer4;
    begin
      if (P.Status and 3) = 3 then
      begin
        var A := P.Origin + I * 4;
        if (A < 16384) or (A + 4 > P.Count) then Exit(Integer4(0, 0, 0, 0));
        Exit(Integer4(Fetch(A), Fetch(A + 1), Fetch(A + 2), Fetch(A + 3) shr 5));
      end;
      var A := P.Origin + I * 2;
      if (A < 16384) or (A + 2 > P.Count) then Exit(Integer4(0, 0, 0, 0));
      var V := (Fetch(A) shl 8) or Fetch(A + 1);
      var C := ((V and 1) shl 2) or (Fetch(P.Hidden + ((A - 16384) shr 1)) and 3);
      Result := Integer4((V shr 8) and 248, (V shr 3) and 248, (V shl 2) and 248, C);
    end;

    function Filter(I, RepeatRow: Integer): Integer4;
    begin
      var C := Raw(I);
      if (P.Status and 512) <> 0 then C.A := 7;
      var S := P.Stride;
      if C.A = 7 then
      begin
        if (P.Status and 65536) = 0 then Exit(C);
        var Below := S;
        if RepeatRow <> 0 then Below := 0;
        var Q := C.RGB shr 3;
        var D := Integer3(0, 0, 0);
        for var J := -1 to 1 do
        begin
          D := D + Clamp((Raw(I - S + J).RGB shr 3) - Q, -1, 1);
          D := D + Clamp((Raw(I + Below + J).RGB shr 3) - Q, -1, 1);
          if J <> 0 then D := D + Clamp((Raw(I + J).RGB shr 3) - Q, -1, 1);
        end;
        Result := Integer4(C.RGB + D, 7);
        Exit;
      end;
      // The centre contributes twice so an isolated neighbour extremum
      // is discarded without ever discarding the centre itself.
      var Lo := C.RGB;
      var Hi := C.RGB;
      var Lo2 := Lo;
      var Hi2 := Hi;
      for var J := 0 to 5 do
      begin
        var Offset := -S - 1;
        if J = 1 then Offset := -S + 1;
        if J = 2 then Offset := -2;
        if J = 3 then Offset := 2;
        if J = 4 then
        begin
          Offset := S - 1;
          if RepeatRow <> 0 then Offset := -2;
        end;
        if J = 5 then
        begin
          Offset := S + 1;
          if RepeatRow <> 0 then Offset := 2;
        end;
        var N := Raw(I + Offset);
        if N.A = 7 then
        begin
          Lo2 := Min(Lo2, Max(Lo, N.RGB));
          Hi2 := Max(Hi2, Min(Hi, N.RGB));
          Lo := Min(Lo, N.RGB);
          Hi := Max(Hi, N.RGB);
        end;
      end;
      var V := (Lo2 + Hi2 - C.RGB * 2) * (7 - C.A) + 4100;
      Result := Integer4((C.RGB + (V shr 3)) and 255, C.A);
    end;

    function Divot(I, RepeatRow: Integer): Integer3;
    begin
      var C := Filter(I, RepeatRow);
      if (P.Status and 16) = 0 then Exit(C.RGB);
      var L := Filter(I - 1, RepeatRow);
      var R := Filter(I + 1, RepeatRow);
      if (C.A and L.A and R.A) = 7 then Exit(C.RGB);
      Result := Max(Min(L.RGB, C.RGB), Min(Max(L.RGB, C.RGB), R.RGB));
    end;

    function Mix32(A, B: Integer3; T: Integer): Integer3;
    begin
      Result := A + (((B - A) * T + 16400) shr 5) - 512;
    end;

    function Column(I, Fraction, RepeatRow: Integer): Integer3;
    begin
      var C := Divot(I, RepeatRow);
      if Fraction = 0 then Exit(C);
      Result := Mix32(C, Divot(I + P.Stride, RepeatRow), Fraction);
    end;

    // Jump to the sample's position in the deterministic VI noise stream.
    function Noise(N: Integer): Cardinal;
    begin
      var V := P.Seed;
      var A := Cardinal($343FD);
      var B := Cardinal($269EC3);
      var Steps := N;
      while Steps > 0 do
      begin
        if (Steps and 1) <> 0 then V := V * A + B;
        B := B * (A + 1);
        A := A * A;
        Steps := Steps shr 1;
      end;
      Result := (V shr 16) and $7FFF;
    end;

    function Sample(X, Y: Integer): Cardinal;
    begin
      var SX := P.XStart + X * P.DX;
      var SY := P.YStart + Y * P.DY;
      var Row := SY shr 10;
      var RepeatRow := 0;
      if (Y > 0) and (((SY - P.DY) shr 10) = Row) and (((SY + P.DY) shr 10) <> Row) then RepeatRow := 1;
      var I := Row * P.Stride + (SX shr 10);
      var FX := (SX shr 5) and 31;
      var FY := (SY shr 5) and 31;
      if (P.Status and 768) = 768 then
      begin
        FX := 0;
        FY := 0;
      end;
      var C := Column(I, FY, RepeatRow);
      if FX <> 0 then C := Mix32(C, Column(I + 1, FY, RepeatRow), FX);
      C := Clamp(C, 0, 255);
      var N := Cardinal(0);
      if (P.Status and 4) <> 0 then N := Noise(Y * (P.Last - P.First) + X - P.First + 1);
      if (P.Status and 8) <> 0 then
      begin
        // The 16 KiB before the packed pixels is the CPU gamma table.
        C := Integer3(Fetch(C.R * 64 + Integer(N and 63)),
          Fetch(C.G * 64 + Integer((N shr 6) and 63)),
          Fetch(C.B * 64 + Integer(((N shr 9) and 56) or (N and 7))));
      end
      else if N <> 0 then
        C := Clamp(C + Integer3(Integer(N and 1), Integer((N shr 1) and 1), Integer((N shr 2) and 1)), 0, 255);
      Result := $FF000000 or (Cardinal(C.R) shl 16) or (Cardinal(C.G) shl 8) or Cardinal(C.B);
    end;

    [Vulkan11, LocalSize(8, 8, 1)]
    procedure Main;
    begin
      var X := Integer(GlobalInvocationID.X);
      var Y := Integer(GlobalInvocationID.Y);
      if (X >= P.Width) or (Y >= (P.Height shr 1)) then Exit;
      var I := Y * 2 * P.Width + X;
      if P.Restore < 0 then
      begin
        Output[I] := Input[I];
        Output[I + P.Width] := Input[I + P.Width];
        Exit;
      end;
      var C := Cardinal($FF000000);
      if (X >= P.Left + P.First) and (X < P.Left + P.Last) and (Y >= P.Top) and (Y < P.Top + P.Rows) then
        C := Sample(X - P.Left, Y - P.Top);
      if (P.Status and 64) = 0 then
      begin
        Output[I] := C;
        Output[I + P.Width] := C;
      end
      else
      begin
        Output[I + P.Field * P.Width] := C;
        if P.Restore > 0 then
        begin
          var J := I + (1 - P.Field) * P.Width;
          Output[J] := Input[P.Restore + J];
        end;
      end;
    end;
    ''';

function RestoreVIFrame(const Scanout: IEmulationScanout; const Frame: TEmulatorFrame): IEmulationVideoSurface;

implementation

function RestoreVIFrame(const Scanout: IEmulationScanout; const Frame: TEmulatorFrame): IEmulationVideoSurface;
begin
  Result := nil;
  if (Scanout = nil) or (Frame.Width <= 0) or (Frame.Height <= 0) or Odd(Frame.Height) or
    (Int64(Frame.Width) * Frame.Height <> Length(Frame.Pixels)) then
    Exit;
  // A snapshot stores the completed VI picture. Re-rendering the current
  // registers would consume noise and could replace the other woven field.
  var Bytes := Length(Frame.Pixels) * SizeOf(Cardinal);
  var Data := Scanout.BeginUpload(Bytes);
  if Data = nil then
    Exit;
  Move(Frame.Pixels[0], Data^, Bytes);
  var P := Default(TVIScanParams);
  P.Width := Frame.Width;
  P.Height := Frame.Height;
  P.Restore := -1;
  Result := Scanout.Render(P.Width, P.Height, P, SizeOf(P), nil);
end;

end.

