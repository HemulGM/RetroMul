{$I PS2GSLLETables.pasm}
type
  TPush = record
    BP, BW, Format, X0, Y0, W, H, Scale, Mode, Bits: Cardinal;
    SourceBP, SourceBW, SourceFormat, SX, SY: Cardinal;
  end;
var
  [Binding(0, 0)]
  RAM: array of Cardinal;
  [Binding(0, 1), ReadOnly]
  Plane: array of Cardinal;
  [PushConstant]
  PC: TPush;

{$I PS2GSAddress.pasm}

// Round normalized depth exactly as the host's Trunc(z * 2^bits + 0.5).
function DepthValue(Raw: Cardinal): Cardinal;
begin
  var Cap := $FFFFFFFF shr (Cardinal(32) - PC.Bits);
  if PC.Mode = 2 then
  begin
    var D := Raw and $FFFFFF;
    if D = $FFFFFF then
      Exit(Cap);
    if PC.Bits = 16 then
      Exit(Min((D + 128) shr 8, Cap));
    if PC.Bits = 24 then
      Exit(Min(D + (D shr 23), Cap));
    Exit((D shl 8) + ((D + 32768) shr 16));
  end;
  if (Raw and $80000000) <> 0 then
    Exit(0);
  if Raw >= $3F800000 then
    Exit(Cap);
  var M := (Raw and $007FFFFF) or $00800000;
  var Right := 150 - Integer(PC.Bits) - Integer(Raw shr 23);
  if Right <= 0 then
    Exit(M shl Cardinal(-Right));
  if Right > 24 then
    Exit(0);
  Result := Min(((M shr Cardinal(Right - 1)) + Cardinal(1)) shr 1, Cap);
end;

function ValueAt(X, Y: Cardinal): Cardinal;
begin
  var U := X - PC.X0;
  if PC.Mode = 3 then
  begin
    var V := RawTexel(PC.SourceBP, PC.SourceBW, PC.SX + U, PC.SY + Y, PC.SourceFormat);
    if (PC.SourceFormat = 1) or (PC.SourceFormat = $31) then
      V := V and $FFFFFF;
    Exit(V);
  end;
  var Center := PC.Scale div 2;
  var C := Plane[((Y * PC.Scale + Center) * PC.W + U) * PC.Scale + Center];
  if PC.Mode <> 0 then
    Exit(DepthValue(C));
  if PC.Bits = 16 then
    Exit(((C shr 3) and 31) or ((C shr 6) and $3E0) or ((C shr 9) and $7C00) or ((C shr 16) and $8000));
  Result := C;
end;

[Vulkan11, LocalSize(8, 8, 1)]
procedure Main;
begin
  var Q := GlobalInvocationID.XY;
  if Q.Y >= PC.H then
    Exit;
  var Y := Q.Y + PC.Y0;
  var Last := PC.X0 + PC.W;
  if PC.Bits = 16 then
  begin
    // Adjacent halfwords are eight pixels apart. One invocation owns both,
    // preserving the other half at the edges of an unaligned rectangle.
    var X := (PC.X0 and $FFFFFFF0) + ((Q.X shr 3) shl 4) + (Q.X and 7);
    if X >= Last then
      Exit;
    var At := Address16(PC.BP, PC.BW, X, Y, PC.Format) shr 1;
    var C := RAM[At];
    if X >= PC.X0 then
      C := (C and $FFFF0000) or (ValueAt(X, Q.Y) and $FFFF);
    if (X + 8 >= PC.X0) and (X + 8 < Last) then
      C := (C and $FFFF) or (ValueAt(X + 8, Q.Y) shl 16);
    RAM[At] := C;
  end
  else
  begin
    var X := PC.X0 + Q.X;
    if X >= Last then
      Exit;
    var C := ValueAt(X, Q.Y);
    // Indexed destinations share a word across independent invocations.
    // The host proved that no two invocations touch the same lane.
    if PC.Format = $13 then
    begin
      var A := Address8(PC.BP, PC.BW, X, Y);
      var Shift := (A and 3) * 8;
      AtomicAnd(RAM[A shr 2], not (Cardinal(255) shl Shift));
      AtomicOr(RAM[A shr 2], (C and 255) shl Shift);
      Exit;
    end;
    if PC.Format = $14 then
    begin
      var A := Address4(PC.BP, PC.BW, X, Y);
      var Shift := (A and 7) * 4;
      AtomicAnd(RAM[A shr 3], not (Cardinal(15) shl Shift));
      AtomicOr(RAM[A shr 3], (C and 15) shl Shift);
      Exit;
    end;
    var At := Address32(PC.BP, PC.BW, X, Y, PC.Format >= $30);
    if PC.Format = $1B then
      C := (RAM[At] and $00FFFFFF) or (C shl 24)
    else if PC.Format = $24 then
      C := (RAM[At] and $F0FFFFFF) or ((C and 15) shl 24)
    else if PC.Format = $2C then
      C := (RAM[At] and $0FFFFFFF) or (C shl 28);
    if PC.Bits = 24 then
      C := (C and $FFFFFF) or (RAM[At] and $FF000000);
    RAM[At] := C;
  end;
end;
