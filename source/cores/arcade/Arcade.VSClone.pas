unit Arcade.VSClone;

interface

uses
  System.SysUtils, System.UITypes, Core.Snapshots, HW.SegaArcade.Cartridge,
  HW.Video.VSClone, HW.Sound.SN76489, HW.Z80, NES.Console;

type
  TVSClone = class
  private
    FNES: TNesConsole;
    FVideo: TVSCloneVideo;
    FZ80: TZ80State;
    FBus: TZ80ReadAndWriteCallbacks;
    FPSG: array[0..1] of TSN76489;
    FSound: TBytes;
    FRAM: array[0..2047] of Byte;
    FPort, FValue, FLatch: Byte;
    FHalt: Boolean;
    FTime, FAudio, FDebt: Integer;
    function Read6502(Address: Word): Byte;
    procedure Write6502(Address: Word; Value: Byte);
  public
    constructor Create(NES: TNesConsole; Cart: TSegaArcadeCartridge);
    destructor Destroy; override;
    procedure Reset;
    procedure Run(const Pixels: TArray<TAlphaColor>; var Audio: TArray<SmallInt>);
    procedure SerializeState(State: TStateArchive);
  end;

implementation

uses
  System.Classes, HW.MOS6502, NES.Bus;

function ReadSound(User: Pointer; Addr: Cardinal): Cardinal;
begin
  var B := TVSClone(User);
  case Addr of
    0..$1FFF:
      Result := B.FSound[Addr];
    $2000..$3FFF:
      Result := B.FRAM[Addr and $7FF];
    $4000..$5FFF:
      begin
        B.FLatch := B.FVideo.Line and $40;
        Z80Interrupt(B.FZ80, 0);
        Result := B.FValue;
      end;
    $6000..$7FFF:
      begin
        if not Odd(Addr) then
          B.FHalt := False;
        Result := $F0 or B.FPort;
      end;
  else
    Result := $FF;
  end;
end;

procedure WriteSound(User: Pointer; Addr, Data: Cardinal);
begin
  var B := TVSClone(User);
  case Addr of
    $2000..$3FFF:
      B.FRAM[Addr and $7FF] := Byte(Data);
    $6000..$7FFF:
      if Addr and 4 = 0 then
        for var I := 0 to 1 do
          if Addr and (1 shl I) <> 0 then
            B.FPSG[I].Write(Byte(Data));
  end;
end;

function TVSClone.Read6502(Address: Word): Byte;
begin
  case Address of
    $2000..$3FFF:
      Exit(FVideo.Read(Address));
    $4000..$4015:
      Exit($FF);
  end;
  Result := FNES.Bus.CpuRead(Address);
end;

procedure TVSClone.Write6502(Address: Word; Value: Byte);
begin
  case Address of
    $2000..$3FFF:
      FVideo.Write(Address, Value);
    $4000..$400F:
      begin
        FPort := Address and 15;
        FValue := Value;
        FHalt := True;
        Z80NonMaskableInterrupt(FZ80);
      end;
    $4010..$4015, $4017:
      Exit;
  else
    FNES.Bus.CpuWrite(Address, Value);
  end;
end;

constructor TVSClone.Create(NES: TNesConsole; Cart: TSegaArcadeCartridge);
begin
  inherited Create;
  FNES := NES;
  FVideo := TVSCloneVideo.Create(Cart['gfx1'], Cart['high'], Cart['low']);
  FSound := Cart['sound'];
  FBus.UserData := Self;
  FBus.ReadCallback := ReadSound;
  FBus.WriteCallback := WriteSound;
  for var I := 0 to 1 do
    FPSG[I] := TSN76489.Create(SN76489TI);
end;

destructor TVSClone.Destroy;
begin
  for var PSG in FPSG do
    PSG.Free;
  FVideo.Free;
  inherited;
end;

procedure TVSClone.Reset;
begin
  FNES.Cpu.Connect(Read6502, Write6502);
  FNES.Cpu.DecimalArithmeticEnabled := True;
  FZ80 := Default(TZ80State);
  Z80StateInitialise(FZ80);
  Z80Reset(FZ80);
  for var PSG in FPSG do
    PSG.Reset(True);
  FVideo.Reset;
  FHalt := False;
  FTime := 0;
  FDebt := 0;
  FAudio := 0;
  FPort := 0;
  FValue := 0;
  FLatch := 0;
end;

procedure TVSClone.Run(const Pixels: TArray<TAlphaColor>; var Audio: TArray<SmallInt>);
const
  LineRate = 5669 * 280;
begin
  SetLength(Audio, 1600);
  var Count := 0;
  // Both processors run at 2 MHz. The sound latch holds the 6502 until
  // the Z80 acknowledges the command on an even address in the top window.
  for var Y := 0 to 279 do
  begin
    FVideo.Line := Y;
    if FLatch = 0 then
      Z80Interrupt(FZ80, Ord((Y + 1) and 64 <> 0));
    if (Y = 240) and FVideo.VBlank then
      FNES.Cpu.TriggerNmi;
    Inc(FTime, 200000000);
    while FTime >= LineRate do
    begin
      Dec(FTime, LineRate);
      if FDebt <= 0 then
        Inc(FDebt, Z80DoInstruction(FZ80, FBus));
      Dec(FDebt);
      FNES.Bus.CpuCycle := FNES.Bus.CpuCycle + 1;
      FNES.Bus.ClockIo;
      if not FHalt then
        FNES.Cpu.Clock;
      FPSG[0].Advance(1);
      FPSG[1].Advance(2);
      Inc(FAudio, 44100);
      if FAudio >= 2000000 then
      begin
        Dec(FAudio, 2000000);
        Audio[Count] := (FPSG[0].Sample + FPSG[1].Sample) div 2;
        Audio[Count + 1] := Audio[Count];
        Inc(Count, 2);
      end;
    end;
    if Y < 240 then
      FVideo.Render(Pixels);
  end;
  SetLength(Audio, Count);
  FNES.Bus.ClockCoinFrame;
  FNES.CheckCpuState;
end;

procedure TVSClone.SerializeState(State: TStateArchive);
begin
  FVideo.SerializeState(State);
  State.Field(FZ80, SizeOf(FZ80));
  State.Field(FRAM, SizeOf(FRAM));
  State.Field(FPort, 1);
  State.Field(FValue, 1);
  State.Field(FLatch, 1);
  State.Field(FHalt, 1);
  State.Field(FTime, 4);
  State.Field(FAudio, 4);
  State.Field(FDebt, 4);
  if (Cardinal(FTime) >= 5669 * 280) or (Cardinal(FAudio) >= 2000000) or (Cardinal(FDebt) > 1024) then
    raise EReadError.Create('VS. Z80');
  for var PSG in FPSG do
    PSG.SerializeState(State);
end;

end.

