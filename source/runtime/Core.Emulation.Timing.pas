unit Core.Emulation.Timing;

interface

type
  // Worker throughput over wall time, independent of the hardware frame rate.
  // Reset at pause, reset or snapshot load so idle time does not lower the rate.
  TEmulationFrameRate = record
  private
    FStartFrame, FPublishedFrames: UInt64;
    FStartTicks, FLastFrameTicks, FLastFrameInterval: Int64;
    FValue: Double;
    FInitialized: Boolean;
  public
    procedure Reset; overload;
    procedure Reset(FrameNumber: UInt64; TimeStamp: Int64); overload;
    function Update(FrameNumber: UInt64; TimeStamp, Frequency: Int64): Double;
    function Sample(NewFrame: Boolean = True): Double; overload;
    function Sample(NewFrame: Boolean; TimeStamp, Frequency: Int64): Double; overload;
    property Value: Double read FValue;
  end;

implementation

uses
  System.Diagnostics, System.Math;

procedure TEmulationFrameRate.Reset;
begin
  Self := Default(TEmulationFrameRate);
end;

procedure TEmulationFrameRate.Reset(FrameNumber: UInt64; TimeStamp: Int64);
begin
  FStartFrame := FrameNumber;
  FStartTicks := TimeStamp;
  FValue := 0;
  FInitialized := True;
end;

function TEmulationFrameRate.Update(FrameNumber: UInt64; TimeStamp, Frequency: Int64): Double;
begin
  if not FInitialized or (FrameNumber < FStartFrame) or (TimeStamp < FStartTicks) then
    Reset(FrameNumber, TimeStamp);
  var Elapsed := TimeStamp - FStartTicks;
  if (Frequency > 0) and (Elapsed > 0) and (Elapsed >= Frequency div 2) then
  begin
    FValue := (FrameNumber - FStartFrame) * (Frequency / Double(Elapsed));
    FStartFrame := FrameNumber;
    FStartTicks := TimeStamp;
  end;
  Result := FValue;
end;

function TEmulationFrameRate.Sample(NewFrame: Boolean): Double;
begin
  Result := Sample(NewFrame, TStopwatch.GetTimeStamp, TStopwatch.Frequency);
end;

function TEmulationFrameRate.Sample(NewFrame: Boolean; TimeStamp, Frequency: Int64): Double;
begin
  if TimeStamp < FLastFrameTicks then
    Reset;
  if NewFrame then
  begin
    if FPublishedFrames <> 0 then
      FLastFrameInterval := TimeStamp - FLastFrameTicks;
    FLastFrameTicks := TimeStamp;
    Inc(FPublishedFrames);
  end;
  Update(FPublishedFrames, TimeStamp, Frequency);
  // A half-second count quantizes slow output to alternating zero and two FPS.
  // Use the time between actual frames there, and clear the rate if output stops.
  if (Frequency > 0) and (FLastFrameInterval > Frequency div 2) then
  begin
    var Elapsed := TimeStamp - FLastFrameTicks;
    if Elapsed div 2 >= FLastFrameInterval then
      FValue := 0
    else
      FValue := Frequency / Double(Max(FLastFrameInterval, Elapsed));
  end;
  Result := FValue;
end;

end.

