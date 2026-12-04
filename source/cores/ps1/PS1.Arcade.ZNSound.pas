unit PS1.Arcade.ZNSound;

interface

uses
  System.SysUtils, HW.Z80, CPS.QSound, Core.Snapshots;

type
  TZNQSoundBoard = class
  private
    FROM: TBytes;
    FRAM: array[0..$FFF] of Byte;
    FCPU: TZ80State;
    FBus: TZ80ReadAndWriteCallbacks;
    FDSP: TCPSQSound;
    FBank, FCommand: Byte;
    FPending: Boolean;
    FClock: Integer;
    FZ80Cycles, FNextIRQ: Int64;
    class function ReadMemory(Context: Pointer; Address: Cardinal): Cardinal; static;
    class procedure WriteMemory(Context: Pointer; Address, Value: Cardinal); static;
    class function ReadPort(Context: Pointer; Address: Cardinal): Cardinal; static;
    class procedure WritePort(Context: Pointer; Address, Value: Cardinal); static;
  public
    constructor Create(const ProgramROM, SampleROM: TBytes; MainClock: Integer);
    destructor Destroy; override;
    procedure Reset;
    procedure BeginFrame;
    procedure RunTo(MainCycles: Int64);
    function EndFrame: TArray<SmallInt>;
    procedure Command(Value: Byte; MainCycles: Int64);
    procedure SerializeState(State: TStateArchive);
  end;

implementation

const
  SoundClock = 8000000;
  IRQPeriod = SoundClock div 250;

constructor TZNQSoundBoard.Create(const ProgramROM, SampleROM: TBytes; MainClock: Integer);
begin
  inherited Create;
  FROM := ProgramROM;
  FClock := MainClock;
  FDSP := TCPSQSound.Create(SampleROM);
  FBus.UserData := Self;
  FBus.ReadCallback := ReadMemory;
  FBus.WriteCallback := WriteMemory;
  FBus.PortReadCallback := ReadPort;
  FBus.PortWriteCallback := WritePort;
  Reset;
end;

destructor TZNQSoundBoard.Destroy;
begin
  FDSP.Free;
  inherited;
end;

procedure TZNQSoundBoard.Reset;
begin
  FillChar(FRAM, SizeOf(FRAM), 0);
  Z80StateInitialise(FCPU);
  Z80Reset(FCPU);
  FBank := 0;
  FCommand := 0;
  FPending := False;
  FZ80Cycles := 0;
  FNextIRQ := IRQPeriod;
  FDSP.Reset;
end;

class function TZNQSoundBoard.ReadMemory(Context: Pointer; Address: Cardinal): Cardinal;
begin
  var Board := TZNQSoundBoard(Context);
  case Address of
    0..$7FFF:
      Result := Board.FROM[Address];
    $8000..$BFFF:
      begin
        var Offset := Address + Cardinal(Board.FBank) * $4000;
        if Offset >= Cardinal(Length(Board.FROM)) then
          Exit($FF);
        Result := Board.FROM[Offset];
      end;
    $D007:
      Result := Board.FDSP.Status;
    $F000..$FFFF:
      Result := Board.FRAM[Address and $FFF];
  else
    Result := $FF;
  end;
end;

class procedure TZNQSoundBoard.WriteMemory(Context: Pointer; Address, Value: Cardinal);
begin
  var Board := TZNQSoundBoard(Context);
  case Address of
    $D000..$D002:
      Board.FDSP.Write(Address - $D000, Byte(Value));
    $D003:
      Board.FBank := Value and $F;
    $F000..$FFFF:
      Board.FRAM[Address and $FFF] := Byte(Value);
  end;
end;

class function TZNQSoundBoard.ReadPort(Context: Pointer; Address: Cardinal): Cardinal;
begin
  if (Address and $FF) <> 0 then
    Exit($FF);
  var Board := TZNQSoundBoard(Context);
  Board.FPending := False;
  Result := Board.FCommand;
end;

class procedure TZNQSoundBoard.WritePort(Context: Pointer; Address, Value: Cardinal);
begin
end;

procedure TZNQSoundBoard.BeginFrame;
begin
  FDSP.BeginFrame;
end;

procedure TZNQSoundBoard.RunTo(MainCycles: Int64);
begin
  var Target := (MainCycles div FClock) * SoundClock +
    (MainCycles mod FClock) * SoundClock div FClock;
  while FZ80Cycles < Target do
  begin
    if FZ80Cycles >= FNextIRQ then
    begin
      Z80Interrupt(FCPU, 1);
      Inc(FNextIRQ, IRQPeriod);
    end;
    var Cycles := Z80DoInstruction(FCPU, FBus, nil, True);
    Inc(FZ80Cycles, Cycles);
    FDSP.Advance(Cycles);
  end;
end;

function TZNQSoundBoard.EndFrame: TArray<SmallInt>;
begin
  FDSP.EndFrame;
  Result := FDSP.Samples;
end;

procedure TZNQSoundBoard.Command(Value: Byte; MainCycles: Int64);
begin
  RunTo(MainCycles);
  FCommand := Value;
  if not FPending then
    Z80NonMaskableInterrupt(FCPU);
  FPending := True;
end;

procedure TZNQSoundBoard.SerializeState(State: TStateArchive);
begin
  State.Field(FRAM, SizeOf(FRAM));
  State.Field(FCPU, SizeOf(FCPU));
  State.Field(FBank, SizeOf(FBank));
  State.Field(FCommand, SizeOf(FCommand));
  State.Field(FPending, SizeOf(FPending));
  State.Field(FZ80Cycles, SizeOf(FZ80Cycles));
  State.Field(FNextIRQ, SizeOf(FNextIRQ));
  FDSP.SerializeState(State);
end;

end.

