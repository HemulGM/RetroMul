unit GBA.Firmware;

interface

uses
  System.SysUtils;

// Unmodified emibios 0.1.6 (LGPL-3.0-or-later).
// The source and license are in firmware/emibios-0.1.6-source.zip.
function LoadBuiltinGBABIOS: TBytes;

implementation

uses
  System.Classes, Core.EmbeddedFirmware;

{$R 'GBA.Firmware.res' 'GBA.Firmware.rc'}

function LoadBuiltinGBABIOS: TBytes;
const
  BIOSSize = 16384;
begin
  var Stream := OpenEmbeddedFirmware(HInstance, 'R7E47E21F3297E9FC');
  try
    if Stream.Size <> BIOSSize then
      raise EReadError.Create('Invalid built-in GBA BIOS resource');
    SetLength(Result, BIOSSize);
    Stream.ReadBuffer(Result[0], BIOSSize);
  finally
    Stream.Free;
  end;
end;

end.
