unit HW.Arithmetic;

interface

function Add32(A, B: Cardinal): Cardinal; inline;

function Sub32(A, B: Cardinal): Cardinal; inline;

function Mul32(A, B: Cardinal): Cardinal; inline;

function ArithmeticShiftRight(Value: Integer; Bits: Cardinal): Integer; inline;

function S32(Value: Int64): Integer;

function U8(Value: Int64): Byte;

function S16(Value: Int64): SmallInt;

function Sar32(Value: Int64; Bits: Integer): Integer;

implementation

// Explicit modulo arithmetic with wide intermediates; no disabled checks.

function Add32(A, B: Cardinal): Cardinal;
begin
  Result := Cardinal((UInt64(A) + UInt64(B)) and $FFFFFFFF);
end;

function Sub32(A, B: Cardinal): Cardinal;
begin
  Result := Cardinal((UInt64(A) + UInt64($100000000) - UInt64(B)) and $FFFFFFFF);
end;

function Mul32(A, B: Cardinal): Cardinal;
begin
  Result := Cardinal((UInt64(A) * UInt64(B)) and $FFFFFFFF);
end;

function ArithmeticShiftRight(Value: Integer; Bits: Cardinal): Integer;
begin
  if Bits = 0 then
    Exit(Value);

  if Bits >= 32 then
  begin
    if Value < 0 then
      Exit(-1);
    Exit(0);
  end;

  // Shifting the complemented value avoids signed overflow and negative masks.
  if Value < 0 then
    Result := not Integer(Cardinal(not Value) shr Bits)
  else
    Result := Value shr Bits;
end;

function S32(Value: Int64): Integer;
begin
  Value := Value and $FFFFFFFF;
  if Value >= $80000000 then
    Dec(Value, $100000000);
  Result := Value;
end;

function U8(Value: Int64): Byte;
begin
  Result := Value and 255;
end;

function S16(Value: Int64): SmallInt;
begin
  Value := Value and 65535;
  if Value >= 32768 then
    Dec(Value, 65536);
  Result := Value;
end;

function Sar32(Value: Int64; Bits: Integer): Integer;
begin
  Bits := Bits and 31;
  Value := S32(Value);
  if Value >= 0 then
    Result := Value shr Bits
  else
    Result := -((-Value + (Int64(1) shl Bits) - 1) shr Bits);
end;

end.

