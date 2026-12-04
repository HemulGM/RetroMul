unit A5200.Console;

interface

uses
  System.SysUtils, HW.Atari.Machine, HW.Sally, A5200.Cartridge, HW.Video.ANTIC,
  HW.Video.GTIA, HW.Sound.POKEY, A5200.Controller, Core.Emulation.Types,
  Core.Snapshots;

type
  TA5200Console = class(TAtariFrameMachine)
  private
    FCPU: TCPUSally;
    FCartridge: TA5200Cartridge;
    FANTIC: TANTIC;
    FGTIA: TGTIA;
    FPOKEY: TPokeyChip;
    FController: TA5200Controller;
    FRAM: array[0..$3FFF] of Byte;
    FBIOS: TBytes;
    FBus: Byte;
  public
    constructor Create(const Data, BIOS: TBytes; MapperHint: Integer = -1);
    destructor Destroy; override;
    procedure Reset; override;
    procedure SetInput(const Input: TEmulatorInput); override;
    procedure SetKeypad(Port: Integer; Mask: Word); override;
    function ReadMemory(Address: Word): Byte;
    procedure WriteMemory(Address: Word; Value: Byte);
    procedure RunFrame; override;
    procedure SerializeState(State: TStateArchive); override;
    function GetRate: Double; override;
    property CPU: TCPUSally read FCPU;
  end;

implementation

uses
  System.Classes, System.UITypes, HW.MOS6502, HW.Atari.Timing;

constructor TA5200Console.Create(const Data, BIOS: TBytes; MapperHint: Integer);
begin
  inherited Create;
  if Length(BIOS) <> 2048 then
    raise EReadError.Create('Atari 5200 BIOS must be 2048 bytes');
  FBIOS := Copy(BIOS);
  FCartridge := TA5200Cartridge.Create(Data, MapperHint);
  FController := TA5200Controller.Create;
  FGTIA := TGTIA.Create(False, FController.Trigger);
  FPOKEY := TPokeyChip.Create;
  FPOKEY.ReadKey := FController.Keyboard;
  FPOKEY.ReadBreak := FController.TopButton;
  FPOKEY.ReadPot := FController.Pot;
  FANTIC := TANTIC.Create(ReadMemory, AtariNTSCLinesPerFrame);
  FCPU := TCPUSally.Create;
  FCPU.Connect(ReadMemory, WriteMemory);
  FFrame.Width := AtariFrameWidth;
  FFrame.Height := AtariFrameHeight;
  SetLength(FFrame.Pixels, AtariFrameWidth * AtariFrameHeight);
  Reset;
end;

destructor TA5200Console.Destroy;
begin
  FCPU.Free;
  FANTIC.Free;
  FPOKEY.Free;
  FGTIA.Free;
  FController.Free;
  FCartridge.Free;
  inherited;
end;

procedure TA5200Console.Reset;
begin
  FillChar(FRAM, SizeOf(FRAM), 0);
  FBus := $FF;
  FCartridge.Reset;
  FGTIA.Reset;
  FANTIC.Reset;
  FPOKEY.Reset;
  FCPU.Reset;
  FFrame.FrameNumber := 0;
  FFrame.Pixels := Copy(FFrame.Pixels);
  for var I := 0 to High(FFrame.Pixels) do
    FFrame.Pixels[I] := $FF000000;
end;

procedure TA5200Console.SetInput(const Input: TEmulatorInput);
begin
  FController.SetInput(Input);
end;

procedure TA5200Console.SetKeypad(Port: Integer; Mask: Word);
begin
  FController.SetKeypad(Port, Mask);
end;

function TA5200Console.ReadMemory(Address: Word): Byte;
begin
  Result := FBus;
  if Address < $4000 then
    Result := FRAM[Address]
  else if Address < $C000 then
    Result := FCartridge.Read(Address)
  else if Address and $F000 = $C000 then
    Result := FGTIA.Read(Address and 31)
  else if Address and $FF00 = $D400 then
    Result := FANTIC.Read(Address and 15)
  else if Address and $F800 = $E800 then
    Result := FPOKEY.Read(Address and 15, FGTIA.ConsoleControl and 3, FGTIA.ConsoleControl and 4 <> 0)
  else if Address >= $F000 then
    // The 2K kernel ROM is selected throughout F000..FFFF; A11 is a mirror.
    Result := FBIOS[Address and $7FF];
  FBus := Result;
end;

procedure TA5200Console.WriteMemory(Address: Word; Value: Byte);
begin
  FBus := Value;
  if Address < $4000 then
    FRAM[Address] := Value
  else if Address < $C000 then
    FCartridge.Access(Address)
  else if Address and $F000 = $C000 then
    FGTIA.Write(Address and 31, Value)
  else if Address and $FF00 = $D400 then
    FANTIC.Write(Address and 15, Value)
  else if Address and $F800 = $E800 then
    FPOKEY.Write(Address and 15, Value);
end;

function TA5200Console.GetRate: Double;
begin
  Result := AtariNTSCCPUClock / (ANTICCyclesPerLine * AtariNTSCLinesPerFrame);
end;

procedure TA5200Console.RunFrame;
begin
  FFrame.Pixels := Copy(FFrame.Pixels);
  FPOKEY.BeginFrame;
  for var Line := 0 to AtariNTSCLinesPerFrame - 1 do
  begin
    FANTIC.BeginLine(Line, FGTIA);
    for var Cycle := 0 to ANTICCyclesPerLine - 1 do
    begin
      var Halted := FANTIC.Halted(Cycle);
      if FANTIC.TakeNMI then
        FCPU.TriggerAnticNmi(Halted and FANTIC.WaitingForSync);
      FCPU.SetIrqLine(FPOKEY.IRQ);
      if not Halted or (FCPU.NextCycleIsWrite and not FANTIC.DMAActive) then
        FCPU.Clock;
      if FCPU.Jammed then
        raise EInvalidOpException.CreateFmt('Atari 5200 CPU jam at %.4x', [FCPU.JamPc]);
      FANTIC.ClockObjects(Cycle, FGTIA, FBus);
      FPOKEY.Clock(FGTIA.ConsoleControl and 3);
      RenderVideoCycle(FANTIC, FGTIA, Line, Cycle);
    end;
    FANTIC.EndLine;
  end;
  FPOKEY.EndFrame(FSamples);
  Inc(FFrame.FrameNumber);
  FFrame.FramesPerSecond := Rate;
end;

procedure TA5200Console.SerializeState(State: TStateArchive);
begin
  State.Field(FRAM, SizeOf(FRAM));
  State.Field(FBus, SizeOf(FBus));
  State.Field(FFrame.FrameNumber, SizeOf(UInt64));
  FCPU.SerializeState(State);
  FCartridge.SerializeState(State);
  FANTIC.SerializeState(State, State.Version in [1, 2]);
  FGTIA.SerializeState(State, State.Version in [1, 2]);
  FPOKEY.SerializeConsole(State);
  FFrame.Pixels := Copy(FFrame.Pixels);
  State.Field(FFrame.Pixels[0], Length(FFrame.Pixels) * SizeOf(TAlphaColor));
end;

end.

