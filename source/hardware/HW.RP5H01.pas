unit HW.RP5H01;

interface

uses
  System.SysUtils;

type
  TRP5H01 = record
    Counter, Pins: Byte;
    procedure Write(Value: Byte);
    function Read(const ROM: TBytes): Byte;
  end;

implementation

procedure TRP5H01.Write(Value: Byte);
begin
  if (Pins and 9 = 9) and (Value and 8 = 0) then
    Counter := (Counter + 1) and 127;
  if Value and 1 = 0 then
    Counter := 0;
  Pins := Value;
end;

function TRP5H01.Read(const ROM: TBytes): Byte;
begin
  var Address := Counter and 63;
  if Pins and $10 <> 0 then
    Address := Counter and 127;
  Result := ((ROM[Address shr 3] shr (7 - (Address and 7))) and 1) shl 3;
  if Address and 32 = 0 then
    Result := Result or $10;
end;

end.

