unit A8.Firmware;

interface

uses
  System.SysUtils;

function AtariOS(Legacy: Boolean): TBytes;

function AtariBasic: TBytes;

implementation

uses
  System.Classes, Core.EmbeddedFirmware;

{$R 'A8.Firmware.res' 'A8.Firmware.rc'}

function LoadROM(const Name: string; Count: Integer): TBytes;
begin
  var Stream := OpenEmbeddedFirmware(HInstance, Name);
  try
    if Stream.Size <> Count then
      raise EReadError.CreateFmt('Invalid Atari firmware size (%s)', [Name]);
    SetLength(Result, Count);
    Stream.ReadBuffer(Result[0], Count);
  finally
    Stream.Free;
  end;
end;

function AtariOS(Legacy: Boolean): TBytes;
begin
  if Legacy then
    Result := LoadROM('R1E2EBB00D88F465A', $2800)
  else
    Result := LoadROM('R0BFFA2ECA8F05301', $4000);
end;

function AtariBasic: TBytes;
begin
  Result := LoadROM('R412E611771230A1E', $2000);
end;

end.

