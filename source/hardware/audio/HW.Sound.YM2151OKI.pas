unit HW.Sound.YM2151OKI;

interface

uses
  System.SysUtils, HW.Sound.YM2151, Core.Snapshots;

type
  TOKIVoice = record
    Playing: Boolean;
    Position, Ending, Signal, Step, Volume, Output: Integer;
  end;

  TYM2151OKISound = class
  private
    FROM: TBytes;
    FYM: TYM2151;
    FVoices: array[0..3] of TOKIVoice;
    FPending: Integer;
    FPin7: Boolean;
    FFraction, FOutputPhase, FOKIPhase: Int64;
    FCount, FOKIOutput: Integer;
    FBankStart, FBankSize, FBankOffset: Integer;
    FMasterClock: Integer;
    FOKIBankBase: Integer;
    FOKINMKMode: Byte;
    FOKINMKBanks: array[0..3] of Byte;
    function SampleByte(Address: Integer): Byte;
    procedure OKITick;
  public
    Samples: TArray<SmallInt>;
    constructor Create(const ROM: TBytes; MasterClock: Integer = 3579545);
    procedure Reset;
    procedure BeginFrame;
    procedure EndFrame;
    procedure Advance(Cycles: Integer);
    procedure WriteYM(Address, Value: Byte);
    procedure CSM;
    procedure WriteOKI(Value: Byte);
    procedure SetOKIROM(const ROM: TBytes);
    procedure SetOKIRegister(RegisterID, Value: Byte);
    function ClockOKI: Integer;
    function OKIStatus: Byte;
    procedure SetPin7(Value: Boolean);
    procedure SetSampleBank(Start, Size, Offset: Integer);
    procedure SerializeState(State: TStateArchive);
  end;

implementation

uses
  System.Classes, System.Math;

const
  Adjust: array[0..7] of Integer = (-1, -1, -1, -1, 2, 4, 6, 8);
  Steps: array[0..48] of Integer = (16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552);
  Volumes: array[0..15] of Integer = (256, 181, 128, 90, 64, 45, 32, 22, 16, 11, 8, 0, 0, 0, 0, 0);

constructor TYM2151OKISound.Create(const ROM: TBytes; MasterClock: Integer);
begin
  inherited Create;
  if MasterClock <= 0 then
    raise EArgumentException.Create('Invalid CPS audio clock');

  FMasterClock := MasterClock;
  FROM := ROM;
  Reset;
end;

procedure TYM2151OKISound.Reset;
begin
  FYM.Reset;
  FillChar(FVoices, SizeOf(FVoices), 0);
  FPending := -1;
  FPin7 := True;
  FFraction := 0;
  FOutputPhase := 0;
  FOKIPhase := 0;
  FOKIOutput := 0;
  FOKIBankBase := 0;
  FOKINMKMode := 0;
  FillChar(FOKINMKBanks, SizeOf(FOKINMKBanks), 0);
  BeginFrame;
end;

procedure TYM2151OKISound.BeginFrame;
begin
  FCount := 0;
  SetLength(Samples, 2048);
end;

procedure TYM2151OKISound.EndFrame;
begin
  SetLength(Samples, FCount);
end;

procedure TYM2151OKISound.WriteYM(Address, Value: Byte);
begin
  FYM.WriteRegister(Address, Value);
end;

procedure TYM2151OKISound.CSM;
begin
  FYM.CSM;
end;

procedure TYM2151OKISound.SetPin7(Value: Boolean);
begin
  FPin7 := Value;
end;

procedure TYM2151OKISound.SetSampleBank(Start, Size, Offset: Integer);
begin
  if (Start < 0) or (Size < 1) or (Int64(Start) + Size > $40000) or (Offset < 0) or
    (Int64(Offset) + Size > Length(FROM)) then
    raise EArgumentException.Create('Invalid OKI ROM bank');

  FBankStart := Start;
  FBankSize := Size;
  FBankOffset := Offset;
end;

procedure TYM2151OKISound.SetOKIROM(const ROM: TBytes);
begin
  FROM := ROM;
end;

procedure TYM2151OKISound.SetOKIRegister(RegisterID, Value: Byte);
begin
  case RegisterID of
    0:
      WriteOKI(Value);
    $0C:
      SetPin7(Value <> 0);
    $0E:
      FOKINMKMode := Value;
    $0F:
      FOKIBankBase := Integer(Value) shl 18;
    $10..$13:
      FOKINMKBanks[RegisterID and 3] := Value;
  end;
end;

function TYM2151OKISound.ClockOKI: Integer;
begin
  OKITick;
  Result := FOKIOutput;
end;

function TYM2151OKISound.SampleByte(Address: Integer): Byte;
begin
  if FOKINMKMode <> 0 then
  begin
    var Bank := (Address shr 16) and 3;
    if (Address < $400) and ((FOKINMKMode and $80) <> 0) then
      Bank := Address shr 8;
    Address := (Integer(FOKINMKBanks[Bank]) shl 16) or (Address and $FFFF);
  end
  else
    Inc(Address, FOKIBankBase);
  if (FBankSize <> 0) and (Address >= FBankStart) and (Address < FBankStart + FBankSize) then
    Address := FBankOffset + Address - FBankStart;
  if (Address < 0) or (Address >= Length(FROM)) then
    Exit($FF);

  Result := FROM[Address];
end;

function TYM2151OKISound.OKIStatus: Byte;
begin
  Result := $F0;
  for var i := 0 to 3 do
    if FVoices[i].Playing then
      Result := Result or (1 shl i);
end;

procedure TYM2151OKISound.WriteOKI(Value: Byte);
begin
  if FPending >= 0 then
  begin
    var At := FPending * 8;
    if At + 5 < Length(FROM) then
    begin
      var Start := ((Integer(SampleByte(At)) shl 16) or (Integer(SampleByte(At + 1)) shl 8) or SampleByte(At + 2)) and $3FFFF;
      var Ending := ((Integer(SampleByte(At + 3)) shl 16) or (Integer(SampleByte(At + 4)) shl 8) or SampleByte(At + 5)) and $3FFFF;
      for var i := 0 to 3 do
        if (Value and (1 shl (4 + i)) <> 0) and not FVoices[i].Playing and (Start < Ending) then
        begin
          FVoices[i] := Default(TOKIVoice);
          FVoices[i].Playing := True;
          FVoices[i].Position := Start * 2;
          FVoices[i].Ending := (Ending + 1) * 2;
          FVoices[i].Signal := -2;
          FVoices[i].Volume := Volumes[Value and 15];
        end;
    end;
    FPending := -1;
  end
  else if Value and $80 <> 0 then
    FPending := Value and $7F
  else
    for var i := 0 to 3 do
      if Value and (1 shl (3 + i)) <> 0 then
      begin
        FVoices[i].Playing := False;
        FVoices[i].Output := 0;
      end;
end;

procedure TYM2151OKISound.OKITick;
begin
  FOKIOutput := 0;
  for var i := 0 to 3 do
  begin
    var V: ^TOKIVoice;
    V := @FVoices[i];
    if not V.Playing then
      Continue;

    if (V.Position >= V.Ending) or (V.Position div 2 >= Length(FROM)) then
    begin
      V.Playing := False;
      V.Output := 0;
      Continue;
    end;

    var N := (SampleByte(V.Position div 2) shr ((1 - (V.Position and 1)) * 4)) and 15;
    var Step := Steps[V.Step];
    var Delta := Step div 8;
    if N and 1 <> 0 then
      Inc(Delta, Step div 4);
    if N and 2 <> 0 then
      Inc(Delta, Step div 2);
    if N and 4 <> 0 then
      Inc(Delta, Step);
    if N and 8 <> 0 then
      Delta := -Delta;
    V.Signal := EnsureRange(V.Signal + Delta, -2048, 2047);
    V.Step := EnsureRange(V.Step + Adjust[N and 7], 0, 48);
    V.Output := V.Signal * V.Volume div 16;
    Inc(V.Position);
    Inc(FOKIOutput, V.Output);
  end;
end;

procedure TYM2151OKISound.Advance(Cycles: Integer);
begin
  while Cycles > 0 do
  begin
    var Divider := 132;
    if not FPin7 then
      Divider := 165;
    var N := Min(Int64(Cycles), Min(64 - FFraction, Min((Int64(FMasterClock) * Divider - FOKIPhase + 999999) div 1000000,
          (FMasterClock - FOutputPhase + 44099) div 44100)));
    if N <= 0 then
      N := 1;
    Dec(Cycles, N);
    Inc(FFraction, N);
    Inc(FOKIPhase, N * 1000000);
    Inc(FOutputPhase, N * 44100);
    if FFraction >= 64 then
    begin
      Dec(FFraction, 64);
      FYM.Tick;
    end;
    if FOKIPhase >= Int64(FMasterClock) * Divider then
    begin
      FOKIPhase := FOKIPhase mod (Int64(FMasterClock) * Divider);
      OKITick;
    end;
    if FOutputPhase >= FMasterClock then
    begin
      Dec(FOutputPhase, FMasterClock);
      if Length(Samples) < FCount + 2 then
        SetLength(Samples, FCount + 2048);
      Samples[FCount] := EnsureRange((FYM.Left + FOKIOutput * 3 div 10) div 2, -32768, 32767);
      Samples[FCount + 1] := EnsureRange((FYM.Right + FOKIOutput * 3 div 10) div 2, -32768, 32767);
      Inc(FCount, 2);
    end;
  end;
end;

procedure TYM2151OKISound.SerializeState(State: TStateArchive);
begin
  State.Field(FBankStart, SizeOf(FBankStart));
  State.Field(FBankSize, SizeOf(FBankSize));
  State.Field(FBankOffset, SizeOf(FBankOffset));
  if (FBankStart < 0) or (FBankSize < 0) or (Int64(FBankStart) + FBankSize > $40000) or
    (FBankOffset < 0) or (Int64(FBankOffset) + FBankSize > Length(FROM)) then
    raise EArgumentException.Create('Invalid OKI bank state');

  State.Field(FYM.Channels, SizeOf(FYM.Channels));
  State.Field(FYM.Registers, SizeOf(FYM.Registers));
  State.Field(FVoices, SizeOf(FVoices));
  State.Field(FPending, SizeOf(FPending));
  State.Field(FPin7, SizeOf(FPin7));
  State.Field(FFraction, SizeOf(FFraction));
  State.Field(FOutputPhase, SizeOf(FOutputPhase));
  State.Field(FOKIPhase, SizeOf(FOKIPhase));
  State.Field(FYM.LFO, SizeOf(FYM.LFO));
  State.Field(FYM.Noise, SizeOf(FYM.Noise));
  State.Field(FYM.NoiseCounter, SizeOf(FYM.NoiseCounter));
  State.Field(FYM.NoiseState, SizeOf(FYM.NoiseState));
  State.Field(FYM.AMDepth, SizeOf(FYM.AMDepth));
  State.Field(FYM.PMDepth, SizeOf(FYM.PMDepth));
  State.Field(FYM.Left, SizeOf(FYM.Left));
  State.Field(FYM.Right, SizeOf(FYM.Right));
  State.Field(FOKIOutput, SizeOf(FOKIOutput));
  State.Field(FYM.KeyMask, SizeOf(FYM.KeyMask));
  State.Field(FYM.CSMActive, SizeOf(FYM.CSMActive));
  if (FFraction < 0) or (FFraction >= 64) or (FOutputPhase < 0) or (FOutputPhase >= FMasterClock) or
    (FOKIPhase < 0) or (FOKIPhase >= Int64(FMasterClock) * 165) or (FPending < -1) or (FPending > 127) then
    raise EReadError.Create('Invalid CPS1 audio state');

  for var V in FVoices do
    if (V.Step < 0) or (V.Step > 48) then
      raise EReadError.Create('Invalid OKI state');

  for var Ch in FYM.Channels do
    if (Ch.Algorithm > 7) or (Ch.FeedbackDivisor > 9) then
      raise EReadError.Create('Invalid OPM state');

  if State.Loading then
    BeginFrame;
end;

end.

