unit MSX.Firmware;

interface

uses
  System.SysUtils, MSX.Machine;

procedure LoadMSXFirmware(Model: TMSXModel; out Main, Sub, Logo, Music: TBytes);

procedure LoadMSXOriginalFirmware(Model: TMSXModel; out Main, Sub, Disk, Music, Kanji, KanjiBasic: TBytes);

function LoadMSXFMPAC: TBytes;

function LoadMSXAudioFirmware(Panasonic: Boolean): TBytes;

implementation

uses
  System.Classes, Core.EmbeddedFirmware;

{$R 'MSX.Firmware.res' 'MSX.Firmware.rc'}

function Firmware(const Name: string; Size: Integer): TBytes;
begin
  var Stream := OpenEmbeddedFirmware(HInstance, Name);
  try
    if Stream.Size <> Size then
      raise EReadError.Create('Invalid MSX firmware: ' + Name);
    SetLength(Result, Size);
    Stream.ReadBuffer(Result[0], Size);
  finally
    Stream.Free;
  end;
end;

function LoadMSXFMPAC: TBytes;
begin
  Result := Firmware('R8C9176097E3C9270', $10000);
end;

function LoadMSXAudioFirmware(Panasonic: Boolean): TBytes;
begin
  if Panasonic then
    Result := Firmware('R2B4659562B97EB7B', $20000)
  else
    Result := Firmware('R2AE386137B1D1E68', $8000);
end;

procedure LoadMSXOriginalFirmware(Model: TMSXModel; out Main, Sub, Disk, Music, Kanji, KanjiBasic: TBytes);
begin
  Main := nil;
  Sub := nil;
  Music := nil;
  Kanji := nil;
  KanjiBasic := nil;
  Disk := Firmware('R8B11576AAD8E2BAA', $4000);
  case Model of
    MSX1:
      Main := Firmware('RC7B049DF43EDCE25', $8000);
    MSX2:
      begin
        Main := Firmware('RAC1E8B793058A104', $8000);
        Sub := Firmware('R56833278DB6C9AE6', $4000);
      end;
    MSX2Plus:
      begin
        Main := Firmware('RBC606CB4A69EFE24', $8000);
        Sub := Firmware('R081978B2D53D1E0E', $4000);
        Music := Firmware('RA130624356C044C1', $4000);
        Kanji := Firmware('RC952837C32FD3826', $40000);
        KanjiBasic := Firmware('R2CBB4DA50C78FE7C', $8000);
      end;
  end;
end;

procedure LoadMSXFirmware(Model: TMSXModel; out Main, Sub, Logo, Music: TBytes);
const
  MainIDs: array[TMSXModel] of string = ('R5088940E6E528704', 'R78815691683C8F9A', 'RD43FE6A5FB8378A3');
  LogoIDs: array[TMSXModel] of string = ('RE89EDF93143DD3F5', 'RF6CC6D254EFD9EF5', 'RFD66F6369913C3FF');
begin
  Main := Firmware(MainIDs[Model], $8000);
  Logo := Firmware(LogoIDs[Model], $4000);
  Sub := nil;
  Music := nil;
  if Model <> MSX1 then
    Sub := Firmware('RCE98E67EE4E8FB7E', $4000);
  if Model = MSX2Plus then
    Music := Firmware('RC87F876C88D46746', $4000);
end;

end.

