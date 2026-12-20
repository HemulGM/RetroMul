unit HW.CIA;

interface

type
  TCIA = packed record
  private
    FRegs: array[0..15] of Byte;
    FCounter, FLatch: array[0..1] of Word;
    FTOD, FAlarm, FReadTOD: array[0..3] of Byte;
    FDivider, FPending, FMask, FTimerPins: Byte;
    FHalted, FLatched: Boolean;
    function TickTimers: Boolean; inline;
    function TickTimer(Index: Integer; Enabled: Boolean): Boolean;
  public
    procedure Reset;
    procedure Clock;
    procedure Clock8520;
    procedure TODPulse;
    procedure BinaryPulse;
    procedure Receive(Value: Byte);
    function Read8520(Address, PortA, PortB: Byte): Byte;
    procedure Write8520(Address, Value: Byte);
    procedure Flag;
    function IRQ: Boolean;
    function DrivenHigh(Port: Integer): Byte;
    function Pins(Port: Integer): Byte;
    function ReadRegister(Address, PortA, PortB: Byte): Byte;
    procedure WriteRegister(Address, Value: Byte);
  end;

implementation

uses
  System.SysUtils;

procedure TCIA.Reset;
begin
  Self := Default(TCIA);
  FCounter[0] := $FFFF;
  FCounter[1] := $FFFF;
  FLatch := FCounter;
  FTOD[3] := 1;
end;

function TCIA.TickTimer(Index: Integer; Enabled: Boolean): Boolean;
begin
  var Control := FRegs[14 + Index];
  var Pin := Byte($40 shl Index);
  if Control and 4 = 0 then
    FTimerPins := FTimerPins and not Pin;
  Result := False;
  if not Enabled or (Control and 1 = 0) then
    Exit;
  Result := FCounter[Index] = 0;
  if not Result then
  begin
    Dec(FCounter[Index]);
    Exit;
  end;
  FCounter[Index] := FLatch[Index];
  FPending := FPending or (1 shl Index);
  FTimerPins := FTimerPins xor Pin;
  if Control and 8 <> 0 then
    FRegs[14 + Index] := Control and $FE;
end;

function TCIA.TickTimers: Boolean;
begin
  Result := TickTimer(0, FRegs[14] and $20 = 0);
  var ModeB := (FRegs[15] shr 5) and 3;
  TickTimer(1, (ModeB = 0) or ((ModeB >= 2) and Result));
end;

procedure TCIA.Clock;
begin
  TickTimers;
end;

procedure TCIA.Clock8520;
begin
  // The binary TOD does not need the 6526 prescaler. In an 8520 state
  // it counts the two Timer A edges per serial bit, including one queued byte.
  if TickTimers and (FDivider <> 0) then
  begin
    Dec(FDivider);
    if FDivider and 15 = 0 then
      FPending := FPending or 8;
  end;
end;

// MOS 8520 uses a 24-bit event counter instead of the 6526 BCD clock.
procedure TCIA.BinaryPulse;
begin
  if FHalted then
    Exit;
  for var I := 0 to 2 do
  begin
    FTOD[I] := Byte(FTOD[I] + 1);
    if FTOD[I] <> 0 then
      Break;
  end;
  if CompareMem(@FTOD, @FAlarm, 3) then
    FPending := FPending or 4;
end;

procedure TCIA.Receive(Value: Byte);
begin
  FRegs[12] := Value;
  FPending := FPending or 8;
end;

function TCIA.Read8520(Address, PortA, PortB: Byte): Byte;
begin
  if Address = 11 then
    Exit($FF);
  // An 8520 read during alarm programming must not freeze the next TOD sample.
  if (Address = 10) and not FLatched and (FRegs[15] and $80 = 0) then
  begin
    FReadTOD := FTOD;
    FLatched := True;
  end;
  Result := ReadRegister(Address, PortA, PortB);
end;

procedure TCIA.Write8520(Address, Value: Byte);
begin
  case Address of
    8..10:
      if FRegs[15] and $80 <> 0 then
        FAlarm[Address - 8] := Value
      else
      begin
        FTOD[Address - 8] := Value;
        if Address <> 9 then
          FHalted := Address = 10;
      end;
    5, 7:
      begin
        WriteRegister(Address, Value);
        var Timer := (Address - 5) div 2;
        if FRegs[14 + Timer] and 8 <> 0 then
          WriteRegister(14 + Timer, FRegs[14 + Timer] or $11);
      end;
    11:
      Exit;
    12:
      begin
        WriteRegister(Address, Value);
        if FRegs[14] and $40 <> 0 then
        begin
          if FDivider > 16 then
            Exit;
          Inc(FDivider, 16);
        end;
      end;
    14:
      begin
        if (FRegs[14] xor Value) and $40 <> 0 then
          FDivider := 0;
        WriteRegister(Address, Value);
      end;
  else
    WriteRegister(Address, Value);
  end;
end;

procedure TCIA.TODPulse;
const
  Limits: array[0..2] of Byte = ($10, $60, $60);
begin
  if FHalted then
    Exit;
  Inc(FDivider);
  if FDivider < 6 - Ord(FRegs[14] and $80 <> 0) then
    Exit;
  FDivider := 0;
  for var Index := 0 to 3 do
  begin
    var Value := FTOD[Index] and $7F;
    Inc(Value);
    if Value and $F = $A then
      Inc(Value, 6);
    if Index = 3 then
    begin
      var HalfDay := FTOD[Index] and $80;
      if Value = $12 then
        HalfDay := HalfDay xor $80
      else if Value >= $13 then
        Value := 1;
      FTOD[Index] := HalfDay or Value;
      Break;
    end;
    if Value < Limits[Index] then
    begin
      FTOD[Index] := Value;
      Break;
    end;
    FTOD[Index] := 0;
  end;
  var Matches := True;
  for var Index := 0 to 3 do
    Matches := Matches and (FTOD[Index] = FAlarm[Index]);
  if Matches then
    FPending := FPending or 4;
end;

procedure TCIA.Flag;
begin
  FPending := FPending or $10;
end;

function TCIA.IRQ: Boolean;
begin
  Result := FPending and FMask <> 0;
end;

function TCIA.DrivenHigh(Port: Integer): Byte;
begin
  Result := FRegs[Port] and FRegs[Port + 2];
end;

function TCIA.Pins(Port: Integer): Byte;
begin
  Result := FRegs[Port] or not FRegs[Port + 2];
  if Port = 1 then
    for var Index := 0 to 1 do
      if FRegs[14 + Index] and 2 <> 0 then
      begin
        var Pin := Byte($40 shl Index);
        Result := (Result and not Pin) or (FTimerPins and Pin);
      end;
end;

function TCIA.ReadRegister(Address, PortA, PortB: Byte): Byte;
begin
  case Address of
    0:
      Result := PortA;
    1:
      Result := PortB;
    4, 6:
      Result := Byte(FCounter[(Address - 4) div 2]);
    5, 7:
      Result := FCounter[(Address - 4) div 2] shr 8;
    8..11:
      begin
        if (Address = 11) and not FLatched then
        begin
          FReadTOD := FTOD;
          FLatched := True;
        end;
        if FLatched then
          Result := FReadTOD[Address - 8]
        else
          Result := FTOD[Address - 8];
        if Address = 8 then
          FLatched := False;
      end;
    13:
      begin
        Result := FPending or (Ord(IRQ) shl 7);
        FPending := 0;
      end;
  else
    Result := FRegs[Address];
  end;
end;

procedure TCIA.WriteRegister(Address, Value: Byte);
const
  TODMasks: array[0..3] of Byte = ($0F, $7F, $7F, $9F);
begin
  case Address of
    4..7:
      begin
        var Index := (Address - 4) div 2;
        if Address and 1 = 0 then
          FLatch[Index] := (FLatch[Index] and $FF00) or Value
        else
        begin
          FLatch[Index] := (FLatch[Index] and $FF) or (Word(Value) shl 8);
          if FRegs[14 + Index] and 1 = 0 then
            FCounter[Index] := FLatch[Index];
        end;
      end;
    8..11:
      begin
        Value := Value and TODMasks[Address - 8];
        if FRegs[15] and $80 <> 0 then
          FAlarm[Address - 8] := Value
        else
        begin
          FTOD[Address - 8] := Value;
          if Address = 11 then
            FHalted := True
          else if Address = 8 then
          begin
            FHalted := False;
            FDivider := 0;
          end;
        end;
      end;
    13:
      if Value and $80 <> 0 then
        FMask := FMask or (Value and $1F)
      else
        FMask := FMask and not Value;
    14, 15:
      begin
        if Value and $10 <> 0 then
          FCounter[Address - 14] := FLatch[Address - 14];
        if (Value and 1 <> 0) and (FRegs[Address] and 1 = 0) then
          FTimerPins := FTimerPins or ($40 shl (Address - 14));
        FRegs[Address] := Value and $EF;
      end;
  else
    FRegs[Address] := Value;
  end;
end;

end.

