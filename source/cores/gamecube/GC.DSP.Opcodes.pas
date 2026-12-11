unit GC.DSP.Opcodes;

interface

const
  DSPCR = $12;
  DSPSR = $13;
  StatusC = $01;
  StatusV = $02;
  StatusZ = $04;
  StatusS = $08;
  StatusAS = $10;
  StatusTB = $20;
  StatusLZ = $40;
  StatusStickyV = $80;
  StatusIE = $0200;
  StatusExternalIE = $0800;
  StatusWide = $4000;
  DSPMemoryAreaMask = $FC00;

type
  TDSPMemoryExtension = record
    LoadAR, LoadDestination, SecondLoadDestination: Integer;
    StoreAR, StoreSource: Integer;
    UpdateAR: Integer;
    UpdateAR3, Indexed, IndexedAR3: Boolean;
  end;

function DSPDecodeMemoryExtension(Op: Byte): TDSPMemoryExtension;

function DSPTestCondition(Flags: Word; Condition: Integer): Boolean;

function DSPInstructionLength(Op: Word): Word;

implementation

function DSPDecodeMemoryExtension(Op: Byte): TDSPMemoryExtension;
begin
  Result := Default(TDSPMemoryExtension);
  Result.LoadAR := -1;
  Result.LoadDestination := -1;
  Result.SecondLoadDestination := -1;
  Result.StoreAR := -1;
  Result.StoreSource := -1;
  Result.UpdateAR := Op and 3;
  Result.Indexed := Op and 4 <> 0;
  case Op shr 4 of
    2, 3:
      begin
        Result.StoreAR := Result.UpdateAR;
        Result.StoreSource := 28 + (Op shr 3 and 3);
      end;
    4..7:
      begin
        Result.LoadAR := Result.UpdateAR;
        Result.LoadDestination := 24 + (Op shr 3 and 7);
      end;
    8..11:
      begin
        Result.LoadAR := 3 * Ord(Op and 2 <> 0);
        Result.LoadDestination := 24 + (Op shr 4 and 3);
        Result.StoreAR := 3 - Result.LoadAR;
        Result.StoreSource := 30 + (Op and 1);
        Result.UpdateAR := 0;
        Result.UpdateAR3 := True;
        Result.IndexedAR3 := Op and 8 <> 0;
      end;
    12..15:
      begin
        if Result.UpdateAR = 3 then
        begin
          Result.UpdateAR := Op shr 5 and 1;
          var Axis := Op shr 4 and 1;
          Result.LoadDestination := 26 + Axis;
          Result.SecondLoadDestination := 24 + Axis;
        end
        else
        begin
          Result.LoadDestination := 24 + (Op shr 4 and 2);
          Result.SecondLoadDestination := 25 + (Op shr 3 and 2);
        end;
        Result.LoadAR := Result.UpdateAR;
        Result.UpdateAR3 := True;
        Result.IndexedAR3 := Op and 8 <> 0;
      end;
  end;
end;

function DSPTestCondition(Flags: Word; Condition: Integer): Boolean;
begin
  var Less := ((Flags and StatusS <> 0) <> (Flags and StatusV <> 0));
  case Condition of
    0:
      Result := not Less;
    1:
      Result := Less;
    2:
      Result := not Less and (Flags and StatusZ = 0);
    3:
      Result := Less or (Flags and StatusZ <> 0);
    4:
      Result := Flags and StatusZ = 0;
    5:
      Result := Flags and StatusZ <> 0;
    6:
      Result := Flags and StatusC = 0;
    7:
      Result := Flags and StatusC <> 0;
    8:
      Result := Flags and StatusAS = 0;
    9:
      Result := Flags and StatusAS <> 0;
    10:
      Result := (Flags and (StatusAS or StatusTB) <> 0) and (Flags and StatusZ = 0);
    11:
      Result := (Flags and (StatusAS or StatusTB) = 0) or (Flags and StatusZ <> 0);
    12:
      Result := Flags and StatusLZ = 0;
    13:
      Result := Flags and StatusLZ <> 0;
    14:
      Result := Flags and StatusV <> 0;
  else
    Result := True;
  end;
end;

function DSPInstructionLength(Op: Word): Word;
begin
  Result := 1;
  case Op and $FFE0 of
    $0060, $0080, $00C0, $00E0:
      Exit(2);
  end;
  if (Op shr 8 in [$11, $16]) or (Op and $FFF0 = $0290) or (Op and $FFF0 = $02B0) then
    Exit(2);
  case Op and $FEFF of
    $0200, $0220, $0240, $0260, $0280, $02A0, $02C0:
      Exit(2);
  end;
end;

end.

