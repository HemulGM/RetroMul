unit C64.VIA6522;

interface

type
  TVIA6522 = packed record
  private
    FPort, FDirection, FInput, FLatched: array[0..1] of Byte;
    FTimer1, FT1Latch, FTimer2: Word;
    FT2Latch, FTimerHigh, FShift, FShiftCount, FShiftClock: Byte;
    FAux, FControl, FFlags, FEnable: Byte;
    FTimer1Armed, FTimer2Armed, FTimer1Delay, FTimer2Delay, FTimer1Pin: Boolean;
    FShiftActive, FShiftOutput, FCA1, FCB1, FCA2, FCB2: Boolean;
    FPulseA, FPulseB: Boolean;
    procedure Timer2Tick;
    procedure ShiftTick;
    procedure AccessPort(Port: Integer);
  public
    procedure Reset;
    procedure Clock;
    procedure SetInput(A, B: Byte);
    procedure SetCA1(Level: Boolean);
    procedure SetCB1(Level: Boolean);
    function IRQ: Boolean;
    function DrivenA: Byte;
    function DrivenB: Byte;
    function CA2: Boolean;
    function CB2: Boolean;
    function ReadRegister(Address: Byte): Byte;
    procedure WriteRegister(Address, Value: Byte);
  end;

implementation

procedure TVIA6522.Reset;
begin
  Self := Default(TVIA6522);
  FTimer1 := $FFFF;
  FT1Latch := $FFFF;
  FTimer2 := $FFFF;
  FInput[0] := $FF;
  FInput[1] := $FF;
  FLatched := FInput;
  FCA1 := True;
  FCB1 := True;
  FCA2 := True;
  FCB2 := True;
  FTimer1Pin := True;
end;

function TVIA6522.DrivenA: Byte;
begin
  Result := FPort[1] and FDirection[1];
end;

function TVIA6522.DrivenB: Byte;
begin
  Result := FPort[0] and FDirection[0];
  if FAux and $80 <> 0 then
    Result := (Result and $7F) or (Ord(FTimer1Pin) shl 7);
end;

function TVIA6522.CA2: Boolean;
begin
  Result := FCA2;
end;

function TVIA6522.CB2: Boolean;
begin
  if FAux and $10 <> 0 then
    Result := FShiftOutput
  else
    Result := FCB2;
end;

function TVIA6522.IRQ: Boolean;
begin
  Result := FFlags and FEnable <> 0;
end;

procedure TVIA6522.ShiftTick;
begin
  if not FShiftActive then
    Exit;
  var Mode := (FAux shr 2) and 7;
  if Mode >= 4 then
  begin
    FShiftOutput := FShift and $80 <> 0;
    FShift := Byte((FShift shl 1) or Ord(FShiftOutput));
  end
  else
    FShift := Byte((FShift shl 1) or Ord(FCB2));
  Inc(FShiftCount);
  if FShiftCount = 8 then
  begin
    FShiftCount := 0;
    FFlags := FFlags or 4;
    FShiftActive := Mode = 4;
  end;
end;

procedure TVIA6522.Timer2Tick;
begin
  if (FTimer2 = 0) and FTimer2Armed then
  begin
    FTimer2Armed := False;
    FFlags := FFlags or $20;
  end;
  FTimer2 := Word(FTimer2 - 1);
end;

procedure TVIA6522.Clock;
begin
  if FPulseA then
  begin
    FCA2 := True;
    FPulseA := False;
  end;
  if FPulseB then
  begin
    FCB2 := True;
    FPulseB := False;
  end;
  if FTimer1Delay then
    FTimer1Delay := False
  else if (FTimer1 = 0) and FTimer1Armed then
  begin
    FFlags := FFlags or $40;
    if FAux and $40 <> 0 then
    begin
      FTimer1 := FT1Latch;
      FTimer1Delay := True;
      FTimer1Pin := not FTimer1Pin;
    end
    else
    begin
      FTimer1 := $FFFF;
      FTimer1Armed := False;
      FTimer1Pin := True;
    end;
  end
  else
    FTimer1 := Word(FTimer1 - 1);
  if FTimer2Delay then
    FTimer2Delay := False
  else if FAux and $20 = 0 then
    Timer2Tick;
  if not FShiftActive then
    Exit;
  case (FAux shr 2) and 7 of
    1, 4, 5:
      if FShiftClock = 0 then
      begin
        FShiftClock := FT2Latch;
        ShiftTick;
      end
      else
        Dec(FShiftClock);
    2, 6:
      ShiftTick;
  end;
end;

procedure TVIA6522.SetInput(A, B: Byte);
begin
  if (FAux and $20 <> 0) and (FInput[0] and $40 <> 0) and (B and $40 = 0) then
    Timer2Tick;
  FInput[0] := B;
  FInput[1] := A;
end;

procedure TVIA6522.SetCA1(Level: Boolean);
begin
  if FCA1 = Level then
    Exit;
  FCA1 := Level;
  if Level = (FControl and 1 <> 0) then
  begin
    FFlags := FFlags or 2;
    FLatched[1] := FInput[1];
    if FControl and $0E = $08 then
      FCA2 := True;
  end;
end;

procedure TVIA6522.SetCB1(Level: Boolean);
begin
  if FCB1 = Level then
    Exit;
  FCB1 := Level;
  if Level and (((FAux shr 2) and 7) in [3, 7]) then
    ShiftTick;
  if Level = (FControl and $10 <> 0) then
  begin
    FFlags := FFlags or $10;
    FLatched[0] := FInput[0];
    if FControl and $E0 = $80 then
      FCB2 := True;
  end;
end;

procedure TVIA6522.AccessPort(Port: Integer);
begin
  if Port = 1 then
  begin
    FFlags := FFlags and not 2;
    if (FControl and $0A) <> 2 then
      FFlags := FFlags and not 1;
    case (FControl shr 1) and 7 of
      4:
        FCA2 := False;
      5:
        begin
          FCA2 := False;
          FPulseA := True;
        end;
    end;
  end
  else
  begin
    FFlags := FFlags and not $10;
    if (FControl and $A0) <> $20 then
      FFlags := FFlags and not 8;
    case FControl shr 5 of
      4:
        FCB2 := False;
      5:
        begin
          FCB2 := False;
          FPulseB := True;
        end;
    end;
  end;
end;

function TVIA6522.ReadRegister(Address: Byte): Byte;
begin
  case Address of
    0, 1, 15:
      begin
        var Port := Ord(Address <> 0);
        if Address <> 15 then
          AccessPort(Port);
        if FAux and (2 shr Port) <> 0 then
          Result := FLatched[Port]
        else
          Result := FInput[Port];
        Result := (Result and not FDirection[Port]) or (FPort[Port] and FDirection[Port]);
        if (Port = 0) and (FAux and $80 <> 0) then
          Result := (Result and $7F) or (Ord(FTimer1Pin) shl 7);
      end;
    2, 3:
      Result := FDirection[Address - 2];
    4:
      begin
        FFlags := FFlags and not $40;
        FTimerHigh := Byte(FTimer1 shr 8);
        Result := Byte(FTimer1);
      end;
    5:
      Result := FTimerHigh;
    6:
      Result := Byte(FT1Latch);
    7:
      Result := Byte(FT1Latch shr 8);
    8:
      begin
        FFlags := FFlags and not $20;
        Result := Byte(FTimer2);
      end;
    9:
      Result := Byte(FTimer2 shr 8);
    10:
      begin
        Result := FShift;
        FFlags := FFlags and not 4;
        FShiftActive := FAux and $1C <> 0;
        FShiftCount := 0;
        FShiftClock := FT2Latch;
      end;
    11:
      Result := FAux;
    12:
      Result := FControl;
    13:
      Result := FFlags or (Ord(IRQ) shl 7);
  else
    Result := FEnable or $80;
  end;
end;

procedure TVIA6522.WriteRegister(Address, Value: Byte);
begin
  case Address of
    0, 1, 15:
      begin
        var Port := Ord(Address <> 0);
        FPort[Port] := Value;
        if Address <> 15 then
          AccessPort(Port);
      end;
    2, 3:
      FDirection[Address - 2] := Value;
    4, 6:
      FT1Latch := (FT1Latch and $FF00) or Value;
    5, 7:
      begin
        FT1Latch := (Word(Value) shl 8) or (FT1Latch and $FF);
        FFlags := FFlags and not $40;
        if Address = 5 then
        begin
          FTimer1 := FT1Latch;
          FTimerHigh := Value;
          FTimer1Armed := True;
          FTimer1Delay := True;
          FTimer1Pin := False;
        end;
      end;
    8:
      FT2Latch := Value;
    9:
      begin
        FTimer2 := (Word(Value) shl 8) or FT2Latch;
        FFlags := FFlags and not $20;
        FTimer2Armed := True;
        FTimer2Delay := True;
      end;
    10:
      begin
        FShift := Value;
        FFlags := FFlags and not 4;
        FShiftCount := 0;
        FShiftClock := FT2Latch;
        FShiftActive := FAux and $1C <> 0;
      end;
    11:
      FAux := Value;
    12:
      begin
        FControl := Value;
        FCA2 := Value and $0E <> $0C;
        FCB2 := Value and $E0 <> $C0;
        FPulseA := False;
        FPulseB := False;
      end;
    13:
      FFlags := FFlags and not Value;
    14:
      if Value and $80 <> 0 then
        FEnable := FEnable or (Value and $7F)
      else
        FEnable := FEnable and not Value;
  end;
end;

end.

