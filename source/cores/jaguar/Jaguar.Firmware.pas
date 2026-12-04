unit Jaguar.Firmware;

interface

uses
  System.SysUtils;

function LoadJaguarBIOS: TBytes;

function LoadJaguarCDBIOS: TBytes;

function LoadJaguarNVMBIOS: TBytes;

function LoadJaguarWaveROM: TBytes;

implementation

uses
  System.Classes, Core.EmbeddedFirmware;

{$R 'Jaguar.Firmware.res' 'Jaguar.Firmware.rc'}

function LoadFirmware(const Name: string; Expected: Integer): TBytes;
begin
  var Stream := OpenEmbeddedFirmware(HInstance, Name);
  try
    if Stream.Size <> Expected then
      raise EReadError.Create('Invalid Jaguar BIOS resource');
    SetLength(Result, Expected);
    Stream.ReadBuffer(Result[0], Expected);
  finally
    Stream.Free;
  end;
end;

function LoadJaguarBIOS: TBytes;
begin
  Result := LoadFirmware('R7869A36CE25AEF64', $20000);
end;

function LoadJaguarCDBIOS: TBytes;
begin
  Result := LoadFirmware('RF02A286006EB8C84', $40000);
end;

function LoadJaguarNVMBIOS: TBytes;
begin
  Result := LoadFirmware('R6CAFABB71645C69C', $700);
end;

function LoadJaguarWaveROM: TBytes;
begin
  Result := LoadFirmware('R9A1FB20A3850D478', $1000);
end;

end.

