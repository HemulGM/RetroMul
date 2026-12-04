unit MD.Sound;

interface

type
  TPSGToneState = record
    CountDown: Word;
    CountDownMaster: Word;
    Attenuation: Byte;
    OutputBit: Byte;
  end;

  TPSGNoiseState = record
    CountDown: Word;
    Attenuation: Byte;
    FakeOutputBit: Byte;
    RealOutputBit: Byte;
    FrequencyMode: Byte;
    NoiseType: Byte;
    ShiftRegister: Word;
  end;

  TPSGLatchedCommand = record
    Channel: Byte;
    IsVolumeCommand: Byte;
  end;

  TPSGConfiguration = record
    ToneDisabled: array[0..2] of Byte;
    NoiseDisabled: Byte;
  end;

  TPSGState = record
    Tones: array[0..2] of TPSGToneState;
    Noise: TPSGNoiseState;
    LatchedCommand: TPSGLatchedCommand;
  end;

  TPSG = record
    Configuration: TPSGConfiguration;
    State: TPSGState;
  end;

const
  PSG_NOISE_TYPE_PERIODIC = 0;
  PSG_NOISE_TYPE_WHITE = PSG_NOISE_TYPE_PERIODIC + 1;

const
  PSG_VOLUMES: array[0..15] of array[0..1] of SmallInt = (
    ($1FFF, (-$1FFF)), ($196A, (-$196A)), ($1430, (-$1430)), ($1009, (-$1009)),
    ($0CBD, (-$0CBD)), ($0A1E, (-$0A1E)), ($0809, (-$0809)), ($0662, (-$0662)),
    ($0512, (-$0512)), ($0407, (-$0407)), ($0333, (-$0333)), ($028A, (-$028A)),
    ($0204, (-$0204)), ($019A, (-$019A)), ($0146, (-$0146)), ($0000, (-$0000)));

procedure PSGInitialise(var Psg: TPSG);

procedure PSGDoCommand(var Psg: TPSG; Command: Cardinal);

procedure PSGUpdate(var Psg: TPSG; var SampleBuffer: array of SmallInt);

implementation

procedure PSGInitialise(var Psg: TPSG);
begin
  for var i := 0 to High(Psg.State.Tones) do
  begin
    Psg.State.Tones[i].CountDown := 0;
    Psg.State.Tones[i].CountDownMaster := 0;
    Psg.State.Tones[i].Attenuation := $F;
    Psg.State.Tones[i].OutputBit := 0;
  end;
  Psg.State.Noise.CountDown := 0;
  Psg.State.Noise.Attenuation := $F;
  Psg.State.Noise.FakeOutputBit := 0;
  Psg.State.Noise.RealOutputBit := 0;
  Psg.State.Noise.FrequencyMode := 0;
  Psg.State.Noise.NoiseType := Byte(PSG_NOISE_TYPE_PERIODIC);
  Psg.State.Noise.ShiftRegister := 0;
  Psg.State.LatchedCommand.Channel := 0;
  Psg.State.LatchedCommand.IsVolumeCommand := 0;
end;

procedure PSGDoCommand(var Psg: TPSG; Command: Cardinal);
begin
  var Latch: Byte := Ord((Command and $80) <> 0);
  if Latch <> 0 then
  begin
    Psg.State.LatchedCommand.Channel := Byte((Command shr 5) and 3);
    Psg.State.LatchedCommand.IsVolumeCommand := Ord((Command and $10) <> 0);
  end;
  if Psg.State.LatchedCommand.Channel < Integer(Length(Psg.State.Tones)) then
  begin
    if Psg.State.LatchedCommand.IsVolumeCommand <> 0 then
      Psg.State.Tones[Psg.State.LatchedCommand.Channel].Attenuation := Byte(Command and $F)
    else
    begin
      if Latch <> 0 then
      begin
        Psg.State.Tones[Psg.State.LatchedCommand.Channel].CountDownMaster := Word(Psg.State.Tones[Psg.State.LatchedCommand.Channel].CountDownMaster and (not $F));
        Psg.State.Tones[Psg.State.LatchedCommand.Channel].CountDownMaster := Word(Psg.State.Tones[Psg.State.LatchedCommand.Channel].CountDownMaster or (Command and $F));
      end
      else
      begin
        Psg.State.Tones[Psg.State.LatchedCommand.Channel].CountDownMaster := Word(Psg.State.Tones[Psg.State.LatchedCommand.Channel].CountDownMaster and $F);
        Psg.State.Tones[Psg.State.LatchedCommand.Channel].CountDownMaster := Word(Psg.State.Tones[Psg.State.LatchedCommand.Channel].CountDownMaster or ((Command and $3F) shl 4));
      end;
    end;
  end
  else
  begin
    if Psg.State.LatchedCommand.IsVolumeCommand <> 0 then
      Psg.State.Noise.Attenuation := Byte(Command and $F)
    else
    begin
      if (Command and 4) <> 0 then
        Psg.State.Noise.NoiseType := Byte(PSG_NOISE_TYPE_WHITE)
      else
        Psg.State.Noise.NoiseType := Byte(PSG_NOISE_TYPE_PERIODIC);
      Psg.State.Noise.FrequencyMode := Byte(Command and 3);
      Psg.State.Noise.ShiftRegister := 1;
    end;
  end;
end;

procedure PSGUpdate(var Psg: TPSG; var SampleBuffer: array of SmallInt);
begin
  for var ChannelIndex := Low(Psg.State.Tones) to High(Psg.State.Tones) do
  begin
    if Psg.Configuration.ToneDisabled[ChannelIndex] <> 0 then
      Continue;

    for var SampleIndex := Low(SampleBuffer) to High(SampleBuffer) do
    begin
      if Psg.State.Tones[ChannelIndex].CountDown <> 0 then
        Dec(Psg.State.Tones[ChannelIndex].CountDown);
      if (Psg.State.Tones[ChannelIndex].CountDownMaster <> 0) and (Psg.State.Tones[ChannelIndex].CountDown = 0) then
      begin
        Psg.State.Tones[ChannelIndex].CountDown := Psg.State.Tones[ChannelIndex].CountDownMaster;
        Psg.State.Tones[ChannelIndex].OutputBit := Ord(Psg.State.Tones[ChannelIndex].OutputBit = 0);
      end;
      SampleBuffer[SampleIndex] := SmallInt(SampleBuffer[SampleIndex] +
          PSG_VOLUMES[Psg.State.Tones[ChannelIndex].Attenuation][Psg.State.Tones[ChannelIndex].OutputBit]);
    end;
  end;

  if Psg.Configuration.NoiseDisabled <> 0 then
    Exit;

  for var SampleIndex := Low(SampleBuffer) to High(SampleBuffer) do
  begin
    if Psg.State.Noise.CountDown <> 0 then
      Dec(Psg.State.Noise.CountDown);
    if Psg.State.Noise.CountDown = 0 then
    begin
      if Psg.State.Noise.FrequencyMode = 3 then
        Psg.State.Noise.CountDown := Psg.State.Tones[High(Psg.State.Tones)].CountDownMaster
      else
        Psg.State.Noise.CountDown := $10 shl Psg.State.Noise.FrequencyMode;
      Psg.State.Noise.FakeOutputBit := Ord(Psg.State.Noise.FakeOutputBit = 0);
      if Psg.State.Noise.FakeOutputBit <> 0 then
      begin
        Psg.State.Noise.RealOutputBit := (Psg.State.Noise.ShiftRegister and $8000) shr 15;
        Psg.State.Noise.ShiftRegister := Word((Psg.State.Noise.ShiftRegister shl 1) or Psg.State.Noise.RealOutputBit);
        if Psg.State.Noise.NoiseType = PSG_NOISE_TYPE_WHITE then
          Psg.State.Noise.ShiftRegister := Psg.State.Noise.ShiftRegister xor ((Psg.State.Noise.ShiftRegister and $2000) shr 13);
      end;
    end;
    SampleBuffer[SampleIndex] := SmallInt(SampleBuffer[SampleIndex] +
        PSG_VOLUMES[Psg.State.Noise.Attenuation][Psg.State.Noise.RealOutputBit]);
  end;
end;

end.
