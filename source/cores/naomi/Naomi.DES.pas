unit Naomi.DES;

// DIMM data uses DES ECB. Both the PIC key and words on the G1 bus
// are little endian. Bit numbers in the permutation tables follow FIPS 46.
{$O+}{$R-}{$Q-}{$POINTERMATH ON}

interface

type
  TNaomiDES = record
  private
    Keys: array[0..15, 0..7] of Byte;
    function RoundFunction(R: Cardinal; Round: Integer): Cardinal;
  public
    procedure Init(Key: UInt64);
    procedure Decrypt(Data: PByte; Size: Integer);
  end;

implementation

const
  PC1: array[0..55] of Byte = (
    57, 49, 41, 33, 25, 17, 9, 1, 58, 50, 42, 34, 26, 18, 10, 2, 59, 51, 43, 35, 27, 19, 11, 3, 60, 52, 44, 36,
    63, 55, 47, 39, 31, 23, 15, 7, 62, 54, 46, 38, 30, 22, 14, 6, 61, 53, 45, 37, 29, 21, 13, 5, 28, 20, 12, 4);
  PC2: array[0..47] of Byte = (
    14, 17, 11, 24, 1, 5, 3, 28, 15, 6, 21, 10, 23, 19, 12, 4, 26, 8, 16, 7, 27, 20, 13, 2,
    41, 52, 31, 37, 47, 55, 30, 40, 51, 45, 33, 48, 44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32);
  Perm: array[0..31] of Byte = (
    16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10, 2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25);
  Boxes: array[0..7, 0..63] of Byte = (
    (14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7, 0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8,
    4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0, 15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13),
    (15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10, 3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5,
    0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15, 13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9),
    (10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8, 13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1,
    13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7, 1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12),
    (7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15, 13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9,
    10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4, 3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14),
    (2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9, 14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6,
    4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14, 11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3),
    (12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11, 10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8,
    9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6, 4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13),
    (4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1, 13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6,
    1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2, 6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12),
    (13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7, 1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2,
    7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8, 2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11));

var
  SP: array[0..7, 0..63] of Cardinal;
  InputBits, OutputBits: array[0..7, 0..255] of UInt64;

procedure MakeTables;
begin
  for var I := 0 to 7 do
  begin
    for var J := 0 to 63 do
    begin
      var X := Cardinal(Boxes[I, (J and 32) or ((J and 1) shl 4) or ((J shr 1) and 15)]) shl (28 - I * 4);
      for var K := 0 to 31 do
        SP[I, J] := (SP[I, J] shl 1) or ((X shr (32 - Perm[K])) and 1);
    end;
    for var J := 0 to 255 do
      for var K := 0 to 7 do
      begin
        var Bit := 63 - I * 8 - K;
        var Source := 64 - (58 + (Bit div 8 mod 4) * 2 - Bit div 32 - (Bit mod 8) * 8);
        if J and (1 shl K) <> 0 then
          OutputBits[I, J] := OutputBits[I, J] or (UInt64(1) shl Source);
        if J and (1 shl (Source mod 8)) <> 0 then
          InputBits[Source div 8, J] := InputBits[Source div 8, J] or (UInt64(1) shl (63 - Bit));
      end;
  end;
end;

procedure TNaomiDES.Init(Key: UInt64);
begin
  FillChar(Keys, SizeOf(Keys), 0);
  var Shift := 0;
  for var I := 0 to 15 do
  begin
    Inc(Shift);
    if not (I in [0, 1, 8, 15]) then
      Inc(Shift);
    for var J := 0 to 47 do
    begin
      var Pos := PC2[J] - 1;
      var Index := (Pos + Shift) mod 28 + (Pos div 28) * 28;
      var Part: PByte := @Keys[15 - I, J div 6];
      Part^ := ((Part^ shl 1) or Byte(Key shr (64 - PC1[Index]) and 1)) and 63;
    end;
  end;
end;

function TNaomiDES.RoundFunction(R: Cardinal; Round: Integer): Cardinal;
begin
  var K: PByte := @Keys[Round, 0];
  Result := SP[0, ((R shr 27) or ((R and 1) shl 5)) xor K[0]] or
    SP[1, ((R shr 23) and 63) xor K[1]] or SP[2, ((R shr 19) and 63) xor K[2]] or
    SP[3, ((R shr 15) and 63) xor K[3]] or SP[4, ((R shr 11) and 63) xor K[4]] or
    SP[5, ((R shr 7) and 63) xor K[5]] or SP[6, ((R shr 3) and 63) xor K[6]] or
    SP[7, (((R and 31) shl 1) or (R shr 31)) xor K[7]];
end;

procedure TNaomiDES.Decrypt(Data: PByte; Size: Integer);
begin
  for var Block := 1 to Size div 8 do
  begin
    var V := UInt64(0);
    for var I := 0 to 7 do
      V := V or InputBits[I, Data[I]];
    var L := Cardinal(V shr 32);
    var R := Cardinal(V);
    for var I := 0 to 7 do
    begin
      L := L xor RoundFunction(R, I * 2);
      R := R xor RoundFunction(L, I * 2 + 1);
    end;
    V := (UInt64(R) shl 32) or L;
    var Output := UInt64(0);
    for var I := 0 to 7 do
      Output := Output or OutputBits[I, PByte(@V)[I]];
    PUInt64(Data)^ := Output;
    Inc(Data, 8);
  end;
end;

initialization
  MakeTables;

end.

