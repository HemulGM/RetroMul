unit Amiga.Firmware;

interface

uses
  System.SysUtils, Amiga.Machine;

function AmigaFirmware(Model: TAmigaModel; Legacy: Boolean): TBytes;

implementation

uses
  System.Classes, Core.EmbeddedFirmware;

{$R 'Amiga.Firmware.res' 'Amiga.Firmware.rc'}

function AmigaFirmware(Model: TAmigaModel; Legacy: Boolean): TBytes;
const
  // A500 1.3, A500+ 2.04, A600HD 2.05, A1200 3.1.
  DefaultROM: array[TAmigaModel] of string = ('R1BACF0B73A1835B0', 'R310CD6E91D88EB94', 'RA8F23DE889D89F67', 'R4B65E4452F251537');
begin
  var Name := DefaultROM[Model];
  if Legacy then
    case Model of
      A500: // 1.2
        Name := 'RA8947A2C094B6C09';
      A600: // 1.3, floppy only
        Name := DefaultROM[A500];
      A1200: // 3.0
        Name := 'RA481F0A7DC27AC50';
    end;
  var Stream := OpenEmbeddedFirmware(HInstance, Name);
  try
    var SmallROM := (Model = A500) or ((Model = A600) and Legacy);
    if (SmallROM and (Stream.Size <> $40000)) or (not SmallROM and (Stream.Size <> $80000)) then
      raise EReadError.Create('Select a 256 or 512 KiB Kickstart ROM.');
    SetLength(Result, Stream.Size);
    Stream.ReadBuffer(Result[0], Length(Result));
  finally
    Stream.Free;
  end;
end;

end.

