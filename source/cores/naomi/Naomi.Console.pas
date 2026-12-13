unit Naomi.Console;

{$POINTERMATH ON}

interface

uses
  System.SysUtils, System.Classes, DC.Console, DC.Types, Naomi.DIMM, Naomi.JVS,
  Core.Snapshots;

type
  TNaomiConsole = class
  private
    FDimm: TNaomiDIMM;
    FVertical: Boolean;
  public
    IO: TNaomiJVS;
    Machine: TDCConsole;
    constructor Create(Dimm: TNaomiDIMM; const Bios: TBytes);
    destructor Destroy; override;
    procedure Reset;
    property Vertical: Boolean read FVertical;
    function SaveBattery: TBytes;
    procedure LoadBattery(const Data: TBytes);
    procedure SerializeState(Archive: TStateArchive);
  end;

implementation

constructor TNaomiConsole.Create(Dimm: TNaomiDIMM; const Bios: TBytes);
begin
  inherited Create;
  FDimm := Dimm;
  var Config := Default(TDCConsoleConfig);
  Config.Arcade := True;
  Config.BootROM := Bios;
  Config.HLEBoot := True;
  Config.Cable := TDCCable.VGA;
  Machine := TDCConsole.Create(Config);
  Machine.Holly.G1 := FDimm;
  IO := TNaomiJVS.Create;
  Machine.Maple.Attach(0, 0, IO);
  Reset;
end;

destructor TNaomiConsole.Destroy;
begin
  Machine.Free;
  FDimm.Free;
  inherited;
end;

procedure TNaomiConsole.Reset;
const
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

