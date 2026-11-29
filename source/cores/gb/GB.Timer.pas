unit GB.Timer;

interface

uses
  Core.Snapshots, System.Classes, System.SysUtils, GB.InterruptManager;

type
  TGBFrameClock = procedure of object;

  TGBTimer = class
  private
    class var
      FInstance: TGBTimer;
    class function GetInstance: TGBTimer; static;
  private
    FInterruptManager: TGBInterruptManager;
    FDivider, FControl, FModulo, FCounter, FTicksSinceOverflow: Integer;
    FPreviousBit, FOverflow, FReloadCycle, FColorHardware: Boolean;
    FFrequencyBits: array[0..3] of Integer;
    procedure IncrementCounter;
    procedure UpdateDivider(NewDivider: Integer);
  public
    OnFrameSequencer: TGBFrameClock;
    DoubleSpeed: Boolean;
    function FrameSequencerBit: Boolean;
    function ClocksToFrameSequencerEdge: Integer; inline;
    constructor Create(AInterruptManager: TGBInterruptManager = nil; ColorHardware: Boolean = False); overload;
    procedure Step(StepCount: Integer);
    procedure Tick;
    procedure ClearDivider;
    function GetDivider: Integer;
    function GetCounter: Integer;
    procedure SetCounter(Value: Integer);
    function GetModulo: Integer;
    procedure SetModulo(Value: Integer);
    function GetControl: Integer;
    procedure SetControl(Value: Integer);
    procedure SetDivider(Value: Integer);
    class procedure ReleaseInstance;
    class property Instance: TGBTimer read GetInstance;
    procedure SerializeState(State: TStateArchive);
  end;

implementation

{ TGBTimer }

procedure TGBTimer.ClearDivider;
begin
  UpdateDivider(0);
end;

constructor TGBTimer.Create(AInterruptManager: TGBInterruptManager; ColorHardware: Boolean);
begin
  FColorHardware := ColorHardware;
  FInterruptManager := AInterruptManager;
  if FInterruptManager = nil then
    FInterruptManager := TGBInterruptManager.Instance;
  FFrequencyBits[0] := 9;
  FFrequencyBits[1] := 3;
  FFrequencyBits[2] := 5;
  FFrequencyBits[3] := 7;
  FDivider := 0;
  FControl := 0;
  FModulo := 0;
  FCounter := 0;
  FTicksSinceOverflow := 0;
  FPreviousBit := False;
  FOverflow := False;
end;

function TGBTimer.GetControl: Integer;
begin
  Result := FControl;
end;

function TGBTimer.GetCounter: Integer;
begin
  Result := FCounter;
end;

function TGBTimer.GetDivider: Integer;
begin
  Result := FDivider shr 8;
end;

class function TGBTimer.GetInstance: TGBTimer;
begin
  if FInstance = nil then
    FInstance := TGBTimer.Create;
  Result := FInstance;
end;

function TGBTimer.GetModulo: Integer;
begin
  Result := FModulo;
end;

procedure TGBTimer.IncrementCounter;
begin
  if FOverflow or FReloadCycle then
    Exit;

  Inc(FCounter);
  FCounter := FCounter mod $100;
  if FCounter <> 0 then
    Exit;

  FOverflow := True;
  FTicksSinceOverflow := 0;
end;

class procedure TGBTimer.ReleaseInstance;
begin
  FreeAndNil(FInstance);
end;

procedure TGBTimer.SetControl(Value: Integer);
begin
  // Changing the enabled divider input can clock TIMA without a CPU tick.
  var OldBitPosition := FFrequencyBits[FControl and 3];
  var OldTimerBit := ((FDivider and (1 shl OldBitPosition)) <> 0) and ((FControl and 4) <> 0);
  FControl := Value and 7;
  var NewBitPosition := FFrequencyBits[FControl and 3];
  var NewTimerBit := ((FDivider and (1 shl NewBitPosition)) <> 0) and ((FControl and 4) <> 0);
  if OldTimerBit and not NewTimerBit and (not FColorHardware or ((FControl and 4) <> 0)) then
    IncrementCounter;
  FPreviousBit := NewTimerBit;
end;

procedure TGBTimer.SetCounter(Value: Integer);
begin
  if FReloadCycle then
    Exit;

  FCounter := Value and $FF;
  FOverflow := False;
  FTicksSinceOverflow := 0;
end;

procedure TGBTimer.SetDivider(Value: Integer);
begin
  FDivider := Value;
end;

procedure TGBTimer.SetModulo(Value: Integer);
begin
  FModulo := Value and $FF;
  if FReloadCycle then
    FCounter := FModulo;
end;

procedure TGBTimer.Step(StepCount: Integer);
begin
  while StepCount > 0 do
  begin
    if Assigned(OnFrameSequencer) and (StepCount >= ClocksToFrameSequencerEdge) then
    begin
      Tick;
      Dec(StepCount);
      Continue;
    end;

    // Reload/IRQ and write races remain single-clock events. Between falling
    // edges the divider can advance directly without invoking Tick per clock.
    if FOverflow or FReloadCycle then
    begin
      Tick;
      Dec(StepCount);
      Continue;
    end;

    var Mask := 1 shl FFrequencyBits[FControl and 3];
    var Enabled := (FControl and 4) <> 0;
    var CurrentBit := Enabled and ((FDivider and Mask) <> 0);

    // SetDivider and loaded states may leave a different remembered input.
    if CurrentBit <> FPreviousBit then
    begin
      Tick;
      Dec(StepCount);
      Continue;
    end;

    var Skip := StepCount;
    if Enabled then
    begin
      var UntilEdge := Mask * 2 - (FDivider and (Mask * 2 - 1));
      if Skip >= UntilEdge then
        Skip := UntilEdge - 1;
    end;
    if Skip > 0 then
    begin
      FDivider := (Int64(FDivider) + Skip) and $FFFF;
      FPreviousBit := Enabled and ((FDivider and Mask) <> 0);
      Dec(StepCount, Skip);
    end;
    if StepCount > 0 then
    begin
      Tick;
      Dec(StepCount);
    end;
  end;
end;

procedure TGBTimer.Tick;
begin
  FReloadCycle := False;

  // Advance a pending overflow before the divider can start a new one.
  if FOverflow then
  begin
    Inc(FTicksSinceOverflow);
    if FTicksSinceOverflow = 4 then
    begin
      FCounter := FModulo;
      FInterruptManager.RaiseInterruptByIndex(2);
      FOverflow := False;
      FTicksSinceOverflow := 0;
      FReloadCycle := True;
    end;
  end;
  UpdateDivider((FDivider + 1) and $FFFF);
end;

function TGBTimer.FrameSequencerBit: Boolean;
begin
  var Mask := $1000;
  if DoubleSpeed then
    Mask := $2000;
  Result := (FDivider and Mask) <> 0;
end;

function TGBTimer.ClocksToFrameSequencerEdge: Integer;
begin
  var Period := $2000;
  if DoubleSpeed then
    Period := $4000;
  Result := Period - (FDivider and (Period - 1));
end;

procedure TGBTimer.UpdateDivider(NewDivider: Integer);
begin
  var FrameMask := $1000;
  if DoubleSpeed then
    FrameMask := $2000;
  var PreviousDivider := FDivider;
  FDivider := NewDivider;
  if ((PreviousDivider and FrameMask) <> 0) and ((NewDivider and FrameMask) = 0) and Assigned(OnFrameSequencer) then
    OnFrameSequencer;
  var BitPosition := FFrequencyBits[FControl and 3];
  var TimerBit := ((FDivider and (1 shl BitPosition)) <> 0) and ((FControl and (1 shl 2)) <> 0);
  if not TimerBit and FPreviousBit then
    IncrementCounter;
  FPreviousBit := TimerBit;
end;

procedure TGBTimer.SerializeState(State: TStateArchive);
begin
  State.Field(DoubleSpeed, SizeOf(DoubleSpeed));
  State.Field(FDivider, SizeOf(FDivider));
  State.Field(FControl, SizeOf(FControl));
  State.Field(FModulo, SizeOf(FModulo));
  State.Field(FCounter, SizeOf(FCounter));
  State.Field(FTicksSinceOverflow, SizeOf(FTicksSinceOverflow));
  State.Field(FPreviousBit, SizeOf(FPreviousBit));
  State.Field(FOverflow, SizeOf(FOverflow));
  State.Field(FReloadCycle, SizeOf(FReloadCycle));
  State.Field(FFrequencyBits, SizeOf(FFrequencyBits));
end;

end.

