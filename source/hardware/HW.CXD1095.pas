unit HW.CXD1095;

interface

type
  TCXD1095 = record
  private
    FDirection, FLatch: array[0..4] of Byte;
  public
    procedure Reset;
    function Read(Port, Pins: Byte): Byte;
    function Write(Port, Value: Byte): Byte;
  end;

implementation

procedure TCXD1095.Reset;
begin
  FillChar(FDirection, SizeOf(FDirection), $FF);
  FillChar(FLatch, SizeOf(FLatch), 0);
end;

function TCXD1095.Read(Port, Pins: Byte): Byte;
begin
  if Port > 4 then
    Exit(0);
  Result := (Pins and FDirection[Port]) or (FLatch[Port] and not FDirection[Port]);
  if Port = 4 then
    Result := Result and 15;
end;

function TCXD1095.Write(Port, Value: Byte): Byte;
begin
  Result := 0;
  case Port of
    0..4:
      begin
        FLatch[Port] := Value;
        Result := Value and not FDirection[Port];
      end;
    6:
      for var I := 0 to 3 do
      begin
        FDirection[I] := ($0F * (Value and 1)) or ($F0 * ((Value shr 1) and 1));
        Value := Value shr 2;
      end;
    7:
      FDirection[4] := Value or $F0;
  end;
end;

end.

