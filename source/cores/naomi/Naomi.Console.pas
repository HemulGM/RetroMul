unit Naomi.Console;

{$POINTERMATH ON}

interface

uses
  System.SysUtils, System.Classes, DC.Console, DC.Types, Naomi.DIMM, Naomi.JVS,
  Core.Snapshots, DC.Arcade, Core.Emulation.Types;

type
  TNaomiConsole = class(TDCArcadeConsole)
  private
    FDimm: TNaomiDIMM;
  public
    IO: TNaomiJVS;
    constructor Create(Dimm: TNaomiDIMM; const Bios: TBytes);
    destructor Destroy; override;
    procedure Reset; override;
    procedure SetInput(Player: Integer; const Buttons: TEmulatorButtons; Coin: Boolean); override;
    function SaveBattery: TBytes; override;
    procedure LoadBattery(const Data: TBytes); override;
    procedure SerializeState(Archive: TStateArchive); override;
  end;

implementation

constructor TNaomiConsole.Create(Dimm: TNaomiDIMM; const Bios: TBytes);
begin
  inherited Create;
  FBoardName := 'NAOMI';
  FPlayers := 2;
  FDimm := Dimm;
  var Config := Default(TDCConsoleConfig);
  Config.Arcade := True;
  Config.BootROM := Bios;
  Config.HLEBoot := True;
  Config.Cable := TDCCable.VGA;
  CreateMachine(Config);
  Machine.Holly.G1 := FDimm;
  IO := TNaomiJVS.Create;
  Machine.Maple.Attach(0, 0, IO);
  Reset;
end;

destructor TNaomiConsole.Destroy;
begin
  FDimm.Free;
  inherited;
end;

procedure TNaomiConsole.SetInput(Player: Integer; const Buttons: TEmulatorButtons; Coin: Boolean);
const
  Mask: array[TEmulatorButton] of Word = ($2000, $1000, $0800, $0400, $0200, $0100,
    0, $8000, $0080, $0040, $0020, $0010, $4000);
begin
  if Coin then
    IO.Coins[Player] := (IO.Coins[Player] + 1) and $3FFF;
  IO.Buttons[Player] := 0;
  for var B in Buttons do
    IO.Buttons[Player] := IO.Buttons[Player] or Mask[B];
end;

procedure TNaomiConsole.Reset;
const
  {$IF Defined(CPUARM64) and Defined(ANDROID)}
  Tennis2: array[0..3] of AnsiChar = 'BDS0';
  Tetris: array[0..3] of AnsiChar = 'BGC1';
  Athletics: array[0..3] of AnsiChar = 'BEH3';
  Exelica: array[0..3] of AnsiChar = 'BMA1';
  {$ENDIF}
  RAMBase = $0C000000;
begin
  Machine.Reset;
  FDimm.Reset;
  var RAM := Machine.Memory.RAM;
  // The Japanese H BIOS relocates its service table and routines to RAM.
  if Length(Machine.Config.BootROM) <> DCBootSize then
    raise EReadError.Create('Missing NAOMI BIOS');
  Move(Machine.Config.BootROM[$60000], RAM[$18000], $2000);
  Move(Machine.Config.BootROM[$800], RAM[$1000], $2800);
  // Exception trampolines, interrupt dispatch table and saved CPU context.
  for var Vector in [$100, $400, $600] do
  begin
    Move(Machine.Config.BootROM[$1494], RAM[Vector], 20);
    PCardinal(RAM + Vector + 20)^ := RAMBase + $1CB4;
  end;
  PCardinal(RAM + $614)^ := RAMBase + $1CBA;
  Move(Machine.Config.BootROM[$1474], RAM[$620], 12);
  PCardinal(RAM + $62C)^ := RAMBase + $630;
  for var I := 0 to $41 do
    PCardinal(RAM + $1C0 + I * 4)^ := RAMBase + $1000;
  PCardinal(RAM + $120)^ := RAMBase + $4000;
  PCardinal(RAM + $61C)^ := RAMBase + $4000;
  PCardinal(RAM + $19C)^ := RAMBase + $8000;
  IO.Reset;
  var Header: array[0..$FFF] of Byte;
  FDimm.CopyData(0, @Header[0], SizeOf(Header));
  {$IF Defined(CPUARM64) and Defined(ANDROID)}
  // Only Fast uses these budgets. Identify the set by its header.
  Machine.Renderer.DenseScene := CompareMem(@Header[$134], @Exelica[0], SizeOf(Exelica));
  Machine.Renderer.ReduceLayers := CompareMem(@Header[$134], @Tetris[0], SizeOf(Tetris));
  if CompareMem(@Header[$134], @Tennis2[0], SizeOf(Tennis2)) or
    CompareMem(@Header[$134], @Athletics[0], SizeOf(Athletics)) or
    CompareMem(@Header[$134], @Exelica[0], SizeOf(Exelica)) then
    Machine.AICA.FastARMCycles := 32;
  {$ENDIF}
  // The orientation mask advertises horizontal (bit 0) and vertical
  // (bit 1) cabinets. Keep the normal layout when both are supported.
  FVertical := (Header[$42B] and 3) = 2;
  Move(Header[0], RAM[$20000], SizeOf(Header));
  var Entry := PCardinal(@Header[$420])^;
  var Valid := False;
  for var I := 0 to 7 do
  begin
    var Segment := PCardinal(@Header[$360 + I * 12]);
    var Source := Segment[0];
    if Source = $FFFFFFFF then
      Break;
    var Target := Segment[1] and $1FFFFFFF;
    var Count := Segment[2];
    if (Target < RAMBase) or (Int64(Target) + Count > RAMBase + Machine.Memory.RAMMask + 1) or
      (Int64(Source) + Count > FDimm.Size) then
      raise EReadError.Create('Invalid NAOMI program segment');
    FDimm.CopyData(Source, RAM + (Target - RAMBase), Count);
    if ((Entry and $1FFFFFFF) >= Target) and ((Entry and $1FFFFFFF) < Target + Count) then
      Valid := True;
  end;
  if not Valid or Odd(Entry) then
    raise EReadError.Create('Invalid NAOMI entry point');
  Machine.Boot.EnterProgram(Entry);
  Machine.CPU.SetSR($60000001);
  Machine.CPU.S.VBR := RAMBase;
  Machine.CPU.S.R[0] := Entry;
  Machine.CPU.S.R[15] := $0CC00000;
  Machine.CPU.InvalidateBlocks;
end;

function TNaomiConsole.SaveBattery: TBytes;
begin
  SetLength(Result, SizeOf(IO.EEPROM) + $8000);
  Move(IO.EEPROM, Result[0], SizeOf(IO.EEPROM));
  Move(Machine.Memory.Flash^, Result[SizeOf(IO.EEPROM)], $8000);
end;

procedure TNaomiConsole.LoadBattery(const Data: TBytes);
begin
  if Length(Data) <> SizeOf(IO.EEPROM) + $8000 then
    Exit;
  Move(Data[0], IO.EEPROM, SizeOf(IO.EEPROM));
  Move(Data[SizeOf(IO.EEPROM)], Machine.Memory.Flash^, $8000);
end;

procedure TNaomiConsole.SerializeState(Archive: TStateArchive);
begin
  Machine.SerializeState(Archive);
  FDimm.SerializeState(Archive);
end;

end.

