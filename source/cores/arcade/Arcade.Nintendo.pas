unit Arcade.Nintendo;

interface

uses
  System.SysUtils, NES.Console, HW.SegaArcade.Cartridge, Core.Snapshots,
  Arcade.Board;

type
  TNintendoBoard = class abstract(TArcadeBoard)
  protected
    FGunX, FGunY: Integer;
    procedure BindGun(N: TNesConsole);
    procedure Aim(N: TNesConsole; EnableTrigger: Boolean);
  end;

procedure LoadBoardROM(N: TNesConsole; Cart: TSegaArcadeCartridge; const PRG, CHR: TBytes; Mapper, Mirror: Integer; VS: Boolean);

procedure TransferNES(N: TNesConsole; State: TStateArchive);

implementation

uses
  System.Classes, System.Math, NES.Types, Core.Emulation.Types;

procedure TNintendoBoard.BindGun(N: TNesConsole);
begin
  N.Zapper.Enabled := True;
  N.Zapper.OnReadLight :=
    function(const Mask: TNesZapperMask): Boolean
    begin
      Result := False;
      for var Y := Max(0, FGunY - 4) to Min(239, FGunY + 4) do
        for var X := Max(0, FGunX - 4) to Min(255, FGunX + 4) do
          if Mask[X, Y] <> 0 then
            Exit(True);
    end;
end;

procedure TNintendoBoard.Aim(N: TNesConsole; EnableTrigger: Boolean);
begin
  var K := FInput.Buttons;
  var Stick := FInput.Analog[0];
  if Stick.Valid then
  begin
    FGunX := (Integer(Stick.X) + 32768) * 255 div 65535;
    FGunY := (Integer(Stick.Y) + 32768) * 239 div 65535;
  end;
  FGunX := EnsureRange(FGunX + 3 * (Ord(TEmulatorButton.Right in K) - Ord(TEmulatorButton.Left in K)), 0, 255);
  FGunY := EnsureRange(FGunY + 3 * (Ord(TEmulatorButton.Down in K) - Ord(TEmulatorButton.Up in K)), 0, 239);
  N.Zapper.TriggerPressed := EnableTrigger and (TEmulatorButton.A in K);
end;

procedure LoadBoardROM(N: TNesConsole; Cart: TSegaArcadeCartridge; const PRG, CHR: TBytes; Mapper, Mirror: Integer; VS: Boolean);
begin
  var Image := TMemoryStream.Create;
  try
    var H: array[0..15] of Byte;
    FillChar(H, SizeOf(H), 0);
    H[0] := $4E;
    H[1] := $45;
    H[2] := $53;
    H[3] := $1A;
    H[4] := Length(PRG) div $4000;
    H[5] := Length(CHR) div $2000;
    H[6] := ((Mapper and 15) shl 4) or Mirror;
    H[7] := (Mapper and $F0) or 8 or Ord(VS);
    if not VS then
      H[10] := 7;
    if Length(CHR) = 0 then
      H[11] := 7;
    Image.WriteBuffer(H, SizeOf(H));
    Image.WriteBuffer(PRG[0], Length(PRG));
    if Length(CHR) > 0 then
      Image.WriteBuffer(CHR[0], Length(CHR));
    Image.Position := 0;
    N.LoadRom(Image, Cart.RomSet.Name + '.nes', TRegionOverride.NTSC);
  finally
    Image.Free;
  end;
  var RGB := Cart['palette'];
  if Length(RGB) = 0 then
    Exit;
  var Palette: TArray<UInt32>;
  SetLength(Palette, 64);
  for var I := 0 to 63 do
    Palette[I] := $FF000000 or (Cardinal(RGB[3 * I] * 255 div 7) shl 16) or
      (Cardinal(RGB[3 * I + 1] * 255 div 7) shl 8) or (RGB[3 * I + 2] * 255 div 7);
  N.Ppu.SetCustomPalette(Palette);
end;

procedure TransferNES(N: TNesConsole; State: TStateArchive);
begin
  var Stream := TMemoryStream.Create;
  try
    var Size := 0;
    if not State.Loading then
    begin
      N.SaveMemoryState(Stream);
      Size := Stream.Size;
    end;
    State.Field(Size, SizeOf(Size));
    if (Size < 1) or (Size > 8 * 1024 * 1024) then
      raise EReadError.Create('Nintendo SRAM');
    if State.Loading then
      Stream.Size := Size;
    State.Field(Stream.Memory^, Size);
    if State.Loading then
      N.LoadMemoryState(Stream);
  finally
    Stream.Free;
  end;
end;

end.

