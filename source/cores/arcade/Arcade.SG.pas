unit Arcade.SG;

interface

uses
  System.SysUtils, Core.Snapshots, HW.Sega8.Console, HW.SegaArcade.Cartridge,
  Arcade.Board;

type
  TSGBoard = class(TArcadeBoard)
  private
    FSystem: TSGConsole;
  public
    constructor Create(Cart: TSegaArcadeCartridge); override;
    destructor Destroy; override;
    function ScreenWidth: Integer; override;
    function ScreenHeight: Integer; override;
    function FrameRate: Double; override;
    function ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal; override;
    procedure Reset; override;
    procedure RunFrame; override;
    procedure SerializeState(State: TStateArchive); override;
  end;

implementation

uses
  HW.Sega315, Core.Emulation.Types;

constructor TSGBoard.Create(Cart: TSegaArcadeCartridge);
begin
  inherited;
  var ROM := Copy(Cart['maincpu']);
  var Opcodes: TBytes;
  if Cart.RomSet.Crypto <> 0 then
    DecodeSega315(Cart.RomSet.Crypto, ROM, Opcodes);
  if Cart.RomSet.Inputs = 'derbyrom' then
  begin
    // IC10 daughterboard. D3 -> D7, D7 -> D6, D4 -> D5.
    // The D4/D3 output select in the startup area is still uncertain.
    Opcodes := Copy(ROM);
    for var I := 0 to $3FFF do
    begin
      var D := ROM[I];
      var Common := ((D and 8) shl 4) or ((D and $80) shr 1) or
        ((D and $10) shl 1) or (D and 7);
      ROM[I] := Common or ((D and $20) shr 1) or ((D and $40) shr 3);
      if I < $100 then
        Opcodes[I] := Common or ((D and $60) shr 2)
      else
        Opcodes[I] := ROM[I];
    end;
  end;
  FSystem := TSGConsole.CreateArcade(ROM, Opcodes, Cart.RomSet.Inputs.StartsWith('derby'));
  FPixels := FSystem.VDP.Pixels;
end;

destructor TSGBoard.Destroy;
begin
  FSystem.Free;
  inherited;
end;

function TSGBoard.ScreenWidth: Integer;
begin
  Result := 256;
end;

function TSGBoard.ScreenHeight: Integer;
begin
  Result := 192;
end;

function TSGBoard.FrameRate: Double;
begin
  Result := FSystem.FramesPerSecond;
end;

procedure TSGBoard.Reset;
begin
  FFrameNumber := 0;
  FillChar(FCoins, SizeOf(FCoins), 0);
  FSystem.Reset;
end;

procedure TSGBoard.RunFrame;
var
  Panel: array[0..1] of Byte;
begin
  var Swap := Ord(FCart.RomSet.Inputs = 'chwrestl');
  for var I := 0 to 1 do
  begin
    var K := FInput.PortButtons(I);
    Panel[I xor Swap] := 0;
    for var B := TEmulatorButton.Up to TEmulatorButton.B do
      if B in K then
        Panel[I xor Swap] := Panel[I xor Swap] or (1 shl Ord(B));
  end;
  Panel[0] := Panel[0] or (Ord(TEmulatorButton.Start in FInput.Buttons) shl 6) or
    (Ord(TEmulatorButton.Start in FInput.Buttons2) shl 7);
  Panel[1] := Panel[1] or (Ord(TEmulatorButton.Mode in FInput.Buttons) shl 6) or
    (Ord((FCoins[0] + FCoins[1] > 0) or (TEmulatorButton.Select in FInput.Buttons) or
      (TEmulatorButton.Select in FInput.Buttons2)) shl 7);
  FSystem.SetPanel(not Panel[0], not Panel[1], DIP[0]);
  FSystem.RunFrame;
  FSamples := Copy(FSystem.Samples, 0, FSystem.SampleFrames * 2);
  FinishFrame;
end;

function TSGBoard.ReadAchievementRAM(Address: Cardinal; Buffer: PByte; Count: Cardinal): Cardinal;
begin
  Result := FSystem.ReadAchievementRAM(Address, Buffer, Count);
end;

procedure TSGBoard.SerializeState(State: TStateArchive);
begin
  inherited;
  FSystem.SerializeState(State);
  FPixels := FSystem.VDP.Pixels;
end;

end.
