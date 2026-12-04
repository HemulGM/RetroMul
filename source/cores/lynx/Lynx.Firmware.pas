unit Lynx.Firmware;

interface

uses
  System.SysUtils;

function LoadLynxBIOS: TBytes;

implementation

uses
  System.Classes, Core.EmbeddedFirmware;

{$R 'Lynx.Firmware.res' 'Lynx.Firmware.rc'}

function LoadLynxBIOS: TBytes;
begin
  var Stream := OpenEmbeddedFirmware(HInstance, 'R7C9F9253A042A800');
  try
    if Stream.Size <> 512 then
      raise EReadError.Create('Invalid built-in Lynx BIOS size');
    SetLength(Result, 512);
    Stream.ReadBuffer(Result[0], Length(Result));
  finally
    Stream.Free;
  end;
end;

end.

