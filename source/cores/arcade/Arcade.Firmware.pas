unit Arcade.Firmware;

interface

uses
  System.SysUtils;

function BoardFirmware(CRC: Cardinal; out Data: TBytes): Boolean;

implementation

uses
  System.Classes, Core.EmbeddedFirmware;

{$R 'Arcade.Firmware.res' 'Arcade.Firmware.rc'}

function BoardFirmware(CRC: Cardinal; out Data: TBytes): Boolean;
begin
  Result := False;
  var Name: string;
  case CRC of
    $F71E9526:
      Name := 'R93AF8C18504B1EBC';
    $AA8DC2D8:
      Name := 'RE5A56F23E88D9245';
    $D52FA07A:
      Name := 'R12200CEE0965B871';
    $9ACFFB30:
      Name := 'R44E7B0260971D326';
    $C1232EEE:
      Name := 'R06AE8050A2153F03';
    $30C15E23:
      Name := 'R83A0A94A8AFFD1B4';
    $E5414CA3:
      Name := 'RBCD0F0F88E162D86';
    $A2625C6E:
      Name := 'RC46A503B446411B0';
    $1213EBD4:
      Name := 'RE6A70ED5645CDE5B';
    $48DE65DC:
      Name := 'R557E01721B871FF4';
    $F688AE60:
      Name := 'R74AB14FF163FD6F0';
    $F7722DA3:
      Name := 'R3E6F91506031BADC';
    $D1BE2ADF:
      Name := 'RBAC5A52794CF4242';
    $A4C47570:
      Name := 'RF366D69B77A2C0C5';
  else
    Exit;
  end;
  var Stream := OpenEmbeddedFirmware(HInstance, Name);
  try
    SetLength(Data, Stream.Size);
    Stream.ReadBuffer(Data[0], Length(Data));
    Result := True;
  finally
    Stream.Free;
  end;
end;

end.

