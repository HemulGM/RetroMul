unit Saturn.Firmware;

interface

uses
  System.SysUtils;

function DefaultSaturnBIOSName(Region: Byte): string;

function LoadBuiltinSaturnBIOS(const Name: string): TBytes;

function LoadSaturnCDFirmware: TBytes;

implementation

uses
  System.Classes, Core.EmbeddedFirmware;

{$R 'Saturn.Firmware.res' 'Saturn.Firmware.rc'}

function LoadSaturnCDFirmware: TBytes;
begin
  var Stream := OpenEmbeddedFirmware(HInstance, 'RE17F465B559B2D6C');
  try
    if Stream.Size <> 65536 then
      raise EReadError.Create('Invalid SH-1 CD firmware size');

    SetLength(Result, Stream.Size);
    Stream.ReadBuffer(Result[0], Length(Result));
  finally
    Stream.Free;
  end;
end;

function DefaultSaturnBIOSName(Region: Byte): string;
begin
  if Region in [1, 2] then
    Result := 'sega_101.bin'
  else
    Result := 'mpr-17933.bin';
end;

function LoadBuiltinSaturnBIOS(const Name: string): TBytes;
const
  Names: array[0..2] of string = ('mpr-17933.bin', 'sega_100.bin', 'sega_101.bin');
  IDs: array[0..2] of string = ('R5D0216F063F21EB3', 'R08638CAD3ECB1FC6', 'R191CC5CB6FCE5229');
begin
  for var i := Low(Names) to High(Names) do
    if SameText(Name, Names[i]) then
    begin
      var Stream := OpenEmbeddedFirmware(HInstance, IDs[i]);
      try
        if Stream.Size <> $80000 then
          raise EReadError.Create('Invalid built-in Saturn BIOS size');
        SetLength(Result, Stream.Size);
        Stream.ReadBuffer(Result[0], Length(Result));
      finally
        Stream.Free;
      end;
      Exit;
    end;
  raise EReadError.CreateFmt('Unknown built-in Saturn BIOS: %s', [Name]);
end;

end.

