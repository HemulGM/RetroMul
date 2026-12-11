unit GC.Gekko.Decoder;

interface

const
  GekkoInstructionLineWords = 8;

type
  TGekkoInstructionWords = array[0..GekkoInstructionLineWords - 1] of Cardinal;

  PGekkoInstructionWords = ^TGekkoInstructionWords;

  TGekkoDecodedOpcode = record
    WordValue, Opcode, Immediate: Cardinal;
    RT, RA, RB: Integer;
    Cycles: Byte;
  end;

  TGekkoCachedInterpreter = class
  private
    type
      TDecodedLine = record
        Tag: Cardinal;
        Valid: Boolean;
        Opcodes: array[0..GekkoInstructionLineWords - 1] of TGekkoDecodedOpcode;
      end;
  private
    FLines: array[0..1023] of TDecodedLine;
  public
    function Decode(PhysicalAddress, WordValue: Cardinal; Words: PGekkoInstructionWords): TGekkoDecodedOpcode;
  end;

function DecodeGekkoOpcode(WordValue: Cardinal): TGekkoDecodedOpcode; inline;

function GekkoInstructionCycles(WordValue: Cardinal): Byte;

implementation

function GekkoInstructionCycles(WordValue: Cardinal): Byte;
begin
  // Base execution costs from Dolphin's PowerPC PPCTables. Unrecognized
  // words still consume a cycle when taking the interpreter's trap path.
  Result := 1;
  var XO := WordValue shr 1 and $3FF;
  case WordValue shr 26 of
    4:
      case XO and 31 of
        18:
          Result := 17;
        26:
          Result := 2;
      end;
    7:
      Result := 3;
    17:
      Result := 2;
    19:
      if XO = 50 then
        Result := 2;
    31:
      case XO of
        4, 246, 278, 467:
          Result := 2;
        595, 598, 659:
          Result := 3;
        982:
          Result := 4;
        11, 54, 75, 86, 235, 470, 747, 758, 1014:
          Result := 5;
        459, 491, 971, 1003:
          Result := 40;
      end;
    46, 47:
      Result := 11;
    59:
      if XO and 31 = 18 then
        Result := 17;
    63:
      if XO in [38, 70, 134] then
        Result := 3
      else if XO = 711 then
        Result := 3
      else if XO and 31 = 18 then
        Result := 31;
  end;
end;

function DecodeGekkoOpcode(WordValue: Cardinal): TGekkoDecodedOpcode;
begin
  Result.WordValue := WordValue;
  Result.Opcode := WordValue shr 26;
  Result.RT := Integer(WordValue shr 21 and 31);
  Result.RA := Integer(WordValue shr 16 and 31);
  Result.RB := Integer(WordValue shr 11 and 31);
  Result.Immediate := Cardinal(Integer(SmallInt(Word(WordValue))));
  Result.Cycles := GekkoInstructionCycles(WordValue);
end;

function TGekkoCachedInterpreter.Decode(PhysicalAddress, WordValue: Cardinal; Words: PGekkoInstructionWords): TGekkoDecodedOpcode;
begin
  if Words = nil then
    Exit(DecodeGekkoOpcode(WordValue));
  var Tag := PhysicalAddress and not Cardinal(31);
  var WordIndex := PhysicalAddress shr 2 and 7;
  var Line: ^TDecodedLine := @FLines[PhysicalAddress shr 5 and High(FLines)];
  if not Line^.Valid or (Line^.Tag <> Tag) or (Line^.Opcodes[WordIndex].WordValue <> WordValue) then
  begin
    Line^.Tag := Tag;
    Line^.Valid := True;
    for var Index := 0 to GekkoInstructionLineWords - 1 do
      Line^.Opcodes[Index] := DecodeGekkoOpcode(Words^[Index]);
  end;
  Result := Line^.Opcodes[WordIndex];
end;

end.

