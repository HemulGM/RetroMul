unit GC.GX.Primitives;

interface

uses
  System.SysUtils;

type
  EGameCubeGX = class(Exception);

  TGXPrimitiveKind = (Triangles, Lines, Points);

  TGXIndexGenerator = record
  private
    FPrimitive, FVertexCount, FNext: Integer;
    FKind: TGXPrimitiveKind;
  public
    class function Create(Primitive, VertexCount: Integer): TGXIndexGenerator; static;
    function Next(out A, B, C: Integer): Boolean;
    property Kind: TGXPrimitiveKind read FKind;
  end;

function GXTriangleCount(Primitive, VertexCount: Integer): Integer;

implementation

class function TGXIndexGenerator.Create(Primitive, VertexCount: Integer): TGXIndexGenerator;
begin
  Result := Default(TGXIndexGenerator);
  Result.FPrimitive := Primitive;
  Result.FVertexCount := VertexCount;
  case Primitive of
    $80, $88, $90, $98, $A0:
      Result.FKind := TGXPrimitiveKind.Triangles;
    $A8, $B0:
      Result.FKind := TGXPrimitiveKind.Lines;
    $B8:
      Result.FKind := TGXPrimitiveKind.Points;
  else
    raise EGameCubeGX.CreateFmt('Unsupported GameCube GX primitive %.2x', [Primitive]);
  end;
  if Primitive in [$98, $A0] then
    Result.FNext := 2;
end;

function TGXIndexGenerator.Next(out A, B, C: Integer): Boolean;
begin
  Result := False;
  case FPrimitive of
    $80, $88:
      begin
        var Start := (FNext div 2) * 4;
        if Start + 3 >= FVertexCount then
          Exit;
        A := Start;
        B := Start + 1 + (FNext and 1);
        C := B + 1;
      end;
    $90:
      begin
        A := FNext * 3;
        if A + 2 >= FVertexCount then
          Exit;
        B := A + 1;
        C := A + 2;
      end;
    $98, $A0:
      begin
        if FNext >= FVertexCount then
          Exit;
        C := FNext;
        if FPrimitive = $A0 then
        begin
          A := 0;
          B := C - 1;
        end
        else
        begin
          var Reverse := C and 1;
          A := C - 2 + Reverse;
          B := C - 1 - Reverse;
        end;
      end;
    $A8, $B0:
      begin
        A := FNext;
        if FPrimitive = $A8 then
          A := A * 2;
        if A + 1 >= FVertexCount then
          Exit;
        B := A + 1;
        C := -1;
      end;
    $B8:
      begin
        if FNext >= FVertexCount then
          Exit;
        A := FNext;
        B := -1;
        C := -1;
      end;
  else
    Exit;
  end;
  Inc(FNext);
  Result := True;
end;

function GXTriangleCount(Primitive, VertexCount: Integer): Integer;
begin
  Result := 0;
  case Primitive of
    $80, $88:
      Result := VertexCount div 4 * 2;
    $90:
      Result := VertexCount div 3;
    $98, $A0:
      Result := VertexCount - 2;
    $A8:
      Result := VertexCount div 2 * 2;
    $B0:
      Result := (VertexCount - 1) * 2;
    $B8:
      Result := VertexCount * 2;
  end;
end;

end.

