unit HW.Sound.YM2612;

interface

uses
  System.SysUtils, HW.Arithmetic, HW.Sound.YamahaFM;

type
  TFMLFO = record
    Frequency: Byte;
    AmplitudeModulation: Byte;
    PhaseModulation: Byte;
    SubCounter: Byte;
    Counter: Byte;
    Enabled: Byte;
  end;

  TFMChannelMetadata = record
    State: TFMChannel;
    PanLeft: Byte;
    PanRight: Byte;
  end;

  TFMConfiguration = record
    FMChannelsDisabled: array[0..5] of Byte;
    DacChannelDisabled: Byte;
    LadderEffectDisabled: Byte;
  end;

  TFMTimer = record
    Value: Cardinal;
    Counter: Cardinal;
    Enabled: Byte;
  end;

  TFMChannel3Metadata = record
    Frequencies: array[0..3] of Word;
    PerOperatorFrequenciesEnabled: Byte;
    CsmModeEnabled: Byte;
  end;

  TFMState = record
    Channels: array[0..5] of TFMChannelMetadata;
    Channel3Metadata: TFMChannel3Metadata;
    Port: Byte;
    Address: Byte;
    DacSample: Word;
    DacEnabled: Byte;
    DacTest: Byte;
    RawTimerAValue: Word;
    Timers: array[0..1] of TFMTimer;
    CachedAddress27: Byte;
    CachedUpperFrequencyBits: Byte;
    CachedUpperFrequencyBitsFM3MultiFrequency: Byte;
    LeftoverCycles: Byte;
    Status: Byte;
    BusyFlagCounter: Byte;
    LFO: TFMLFO;
  end;

  TFM = record
    Configuration: TFMConfiguration;
    State: TFMState;
  end;

  TFMAudioCallback = procedure(UserData: Pointer; TotalFrames: Cardinal);

const
  YM2612_CLOCKS_PER_SAMPLE = 144;

procedure FMLFOInitialise(var State: TFMLFO);

function FMLFOSetEnabled(var State: TFMLFO; Enabled: Byte): Byte;

function FMLFOAdvance(var State: TFMLFO): Byte;

function FMConvertTimerAValue(Value: Cardinal): Cardinal;

function FMConvertTimerBValue(Value: Cardinal): Cardinal;

procedure FMInitialise(var Fm: TFM);

procedure FMDoAddress(var Fm: TFM; Port: Cardinal; Address: Cardinal);

procedure FMDoData(var Fm: TFM; Data: Cardinal);

function GetFinalSample(var Fm: TFM; Sample: Integer; Enabled: Byte): Integer;

function FMToNativeSigned(Value: Cardinal): Integer; inline;

procedure FMOutputSamples(var Fm: TFM; var SampleBuffer: array of SmallInt);

procedure FMAdvanceBusy(var Fm: TFM; Cycles: Cardinal); inline;

function FMUpdate(var Fm: TFM; CyclesToDo: Cardinal; FmAudioToBeGenerated: TFMAudioCallback; UserData: Pointer): Cardinal;

implementation

procedure FMLFOInitialise(var State: TFMLFO);
begin
  State.Frequency := 0;
  State.PhaseModulation := 0;
  State.AmplitudeModulation := State.PhaseModulation;
  State.Counter := 0;
  State.SubCounter := Byte(State.Counter);
  State.Enabled := 0;
end;

function FMLFOSetEnabled(var State: TFMLFO; Enabled: Byte): Byte;
begin
  if State.Enabled <> Enabled then
  begin
    State.Enabled := Enabled;
    if Enabled = 0 then
    begin
      State.AmplitudeModulation := 0;
      State.PhaseModulation := State.AmplitudeModulation;
      State.Counter := State.PhaseModulation;
      Exit(1);
    end;
  end;
  Result := 0;
end;

function FMLFOAdvance(var State: TFMLFO): Byte;
const
  THRESHOLDS: array[0..7] of Byte = ($6C, $4D, $47, $43, $3E, $2C, $08, $05);
begin
  var PhaseModulationDivisor: Cardinal;
  var Threshold: Byte := THRESHOLDS[State.Frequency];
  var Temp93: Byte := State.SubCounter;
  Inc(State.SubCounter);

  if (Temp93 and Threshold) = Threshold then
  begin
    State.SubCounter := 0;
    if State.Enabled <> 0 then
    begin
      PhaseModulationDivisor := 4;
      Inc(State.Counter);
      State.Counter := Byte(State.Counter mod $80);
      State.PhaseModulation := Byte(State.Counter div PhaseModulationDivisor);
      State.AmplitudeModulation := Byte(State.Counter * 2);
      if State.AmplitudeModulation >= $80 then
        State.AmplitudeModulation := Byte(State.AmplitudeModulation and $7E)
      else
        State.AmplitudeModulation := Byte(State.AmplitudeModulation xor $7E);
      Exit(Ord(Cardinal(State.Counter mod PhaseModulationDivisor) = 0));
    end;
  end;

  Result := 0;
end;

function FMConvertTimerAValue(Value: Cardinal): Cardinal;
begin
  Exit(Sub32($400, Value));
end;

function FMConvertTimerBValue(Value: Cardinal): Cardinal;
begin
  Exit(Mul32($10, Sub32($100, Value)));
end;

procedure FMInitialise(var Fm: TFM);
begin
  for var i := Low(Fm.State.Channels) to High(Fm.State.Channels) do
  begin
    FMChannelInitialise(Fm.State.Channels[i].State);
    Fm.State.Channels[i].PanLeft := 1;
    Fm.State.Channels[i].PanRight := 1;
  end;
  for var i := 0 to High(Fm.State.Channel3Metadata.Frequencies) do
  begin
    Fm.State.Channel3Metadata.Frequencies[i] := 0;
  end;
  Fm.State.Channel3Metadata.PerOperatorFrequenciesEnabled := 0;
  Fm.State.Channel3Metadata.CsmModeEnabled := 0;
  Fm.State.Port := 0;
  Fm.State.Address := 0;
  Fm.State.DacSample := $100;
  Fm.State.DacEnabled := 0;
  Fm.State.DacTest := 0;
  Fm.State.RawTimerAValue := 0;
  Fm.State.Timers[0].Value := FMConvertTimerAValue(0);
  Fm.State.Timers[0].Counter := FMConvertTimerAValue(0);
  Fm.State.Timers[0].Enabled := 0;
  Fm.State.Timers[1].Value := FMConvertTimerBValue(0);
  Fm.State.Timers[1].Counter := FMConvertTimerBValue(0);
  Fm.State.Timers[1].Enabled := 0;
  Fm.State.CachedAddress27 := 0;
  Fm.State.CachedUpperFrequencyBitsFM3MultiFrequency := 0;
  Fm.State.CachedUpperFrequencyBits := Fm.State.CachedUpperFrequencyBitsFM3MultiFrequency;
  Fm.State.LeftoverCycles := 0;
  Fm.State.Status := 0;
  Fm.State.BusyFlagCounter := 0;
  FMLFOInitialise(Fm.State.LFO);
end;

procedure FMDoAddress(var Fm: TFM; Port: Cardinal; Address: Cardinal);
begin
  Fm.State.Port := Byte(Mul32(Port, 3));
  Fm.State.Address := Byte(Address);
end;

procedure FMDoData(var Fm: TFM; Data: Cardinal);
const
  TABLE: array[0..7] of Cardinal = (0, 1, 2, $FF, 3, 4, 5, $FF);
  OPERATOR_MAPPINGS: array[0..2] of Byte = (2, 0, 1);
begin
  var Fm3PerOperatorFrequenciesEnabled: Byte;
  var Temp125: Cardinal;
  var ChannelIndex: Cardinal;
  var SlotIndex: Cardinal;
  var ChannelIndexScope102: Cardinal;
  var OperatorIndexScrambled: Cardinal;
  var OperatorIndex: Cardinal;
  var Frequency: Cardinal;
  var OperatorIndexScope104: Cardinal;
  var FrequencyScope105: Cardinal;

  Fm.State.Status := Byte(Fm.State.Status or $80);
  Fm.State.BusyFlagCounter := Byte(32 * 6);
  if Fm.State.Address < $30 then
  begin
    if Fm.State.Port = 0 then
    begin
      case Fm.State.Address of
        $22:
          begin
            if FMLFOSetEnabled(Fm.State.LFO, Ord((Data and 8) <> 0)) <> 0 then
            begin
              for var ModulationChannelIndex := Low(Fm.State.Channels) to High(Fm.State.Channels) do
              begin
                FMChannelSetPhaseModulation(Fm.State.Channels[ModulationChannelIndex].State, Fm.State.LFO.PhaseModulation);
              end;
            end;
            Fm.State.LFO.Frequency := Byte(Data and 7);
          end;
        $24:
          begin
            Fm.State.RawTimerAValue := Word(Fm.State.RawTimerAValue and 3);
            Fm.State.RawTimerAValue := Word(Fm.State.RawTimerAValue or (Data shl 2));
            Fm.State.Timers[0].Value := FMConvertTimerAValue(Fm.State.RawTimerAValue);
          end;
        $25:
          begin
            Fm.State.RawTimerAValue := Word(Fm.State.RawTimerAValue and (not 3));
            Fm.State.RawTimerAValue := Word(Fm.State.RawTimerAValue or (Data and 3));
            Fm.State.Timers[0].Value := FMConvertTimerAValue(Fm.State.RawTimerAValue);
          end;
        $26:
          begin
            Fm.State.Timers[1].Value := FMConvertTimerBValue(Data);
          end;
        $27:
          begin
            Fm3PerOperatorFrequenciesEnabled := Ord((Data and $C0) <> 0);
            for var ItemIndex := 0 to High(Fm.State.Timers) do
            begin
              if ((Data and Cardinal(1 shl (Add32(0, ItemIndex)))) <> 0) and ((Fm.State.CachedAddress27 and (1 shl (Add32(0, ItemIndex)))) = 0) then
                Fm.State.Timers[ItemIndex].Counter := Fm.State.Timers[ItemIndex].Value;
              Fm.State.Timers[ItemIndex].Enabled := Ord((Data and Cardinal(1 shl (Add32(2, ItemIndex)))) <> 0);
              if (Data and Cardinal(1 shl (Add32(4, ItemIndex)))) <> 0 then
                Fm.State.Status := Byte(Fm.State.Status and (not (1 shl ItemIndex)));
            end;
            Fm.State.CachedAddress27 := Byte(Data);
            if Fm.State.Channel3Metadata.PerOperatorFrequenciesEnabled <> Fm3PerOperatorFrequenciesEnabled then
            begin
              Fm.State.Channel3Metadata.PerOperatorFrequenciesEnabled := Fm3PerOperatorFrequenciesEnabled;
              for var IScope99Item := 0 to High(Fm.State.Channels[2].State.Operators) do
              begin
                if Fm3PerOperatorFrequenciesEnabled <> 0 then
                  Temp125 := IScope99Item
                else
                  Temp125 := 3;
                FMPhaseSetFrequency(Fm.State.Channels[2].State.Operators[IScope99Item].Phase, Fm.State.LFO.PhaseModulation, Fm.State.Channels[2].State.PhaseModulationSensitivity, Fm.State.Channel3Metadata.Frequencies[Temp125]);
              end;
            end;
            Fm.State.Channel3Metadata.CsmModeEnabled := Ord((Data and $C0) = $80);
          end;
        $28:
          begin
            ChannelIndex := Cardinal(TABLE[(Data mod Cardinal(Length(TABLE)))]);
            if ChannelIndex <> $FF then
            begin
              for var IScope101Item := 0 to High(Fm.State.Channels[ChannelIndex].State.Operators) do
              begin
                FMOperatorSetKeyOn(Fm.State.Channels[ChannelIndex].State.Operators[IScope101Item], Ord((Data and Cardinal(1 shl (Add32(4, IScope101Item)))) <> 0));
              end;
            end;
          end;
        $2A:
          begin
            Fm.State.DacSample := Word(Fm.State.DacSample and 1);
            Fm.State.DacSample := Word(Fm.State.DacSample or (Data shl 1));
          end;
        $2B:
          begin
            Fm.State.DacEnabled := Ord((Data and $80) <> 0);
          end;
        $2C:
          begin
            Fm.State.DacSample := Word(Fm.State.DacSample and (not 1));
            Fm.State.DacSample := Word(Fm.State.DacSample or ((Data shr 3) and 1));
            Fm.State.DacTest := Ord((Data and $20) <> 0);
          end;
      end;
    end;
  end
  else
  begin
    SlotIndex := Cardinal(Fm.State.Address and 3);
    ChannelIndexScope102 := Add32(Fm.State.Port, SlotIndex);

    if SlotIndex <> 3 then
    begin
      if Fm.State.Address < $A0 then
      begin
        OperatorIndexScrambled := Cardinal(ArithmeticShiftRight(Fm.State.Address, 2) and 3);
        OperatorIndex := ((OperatorIndexScrambled shr 1) or (OperatorIndexScrambled shl 1)) and 3;
        case (Fm.State.Address div $10) of
          $30 div $10:
            FMPhaseSetDetuneAndMultiplier(Fm.State.Channels[ChannelIndexScope102].State.Operators[OperatorIndex].Phase, Fm.State.LFO.PhaseModulation, Fm.State.Channels[ChannelIndexScope102].State.PhaseModulationSensitivity, ((Data shr 4) and 7), (Data and $F));
          $40 div $10:
            FMOperatorSetTotalLevel(Fm.State.Channels[ChannelIndexScope102].State.Operators[OperatorIndex], (Data and $7F));
          $50 div $10:
            FMOperatorSetKeyScaleAndAttackRate(Fm.State.Channels[ChannelIndexScope102].State.Operators[OperatorIndex], ((Data shr 6) and 3), (Data and $1F));
          $60 div $10:
            begin
              Fm.State.Channels[ChannelIndexScope102].State.Operators[OperatorIndex].Rates[FM_OPERATOR_ENVELOPE_MODE_DECAY] := Word(Data and $1F);
              Fm.State.Channels[ChannelIndexScope102].State.Operators[OperatorIndex].AmplitudeModulationOn := Ord((Data and $80) <> 0);
            end;
          $70 div $10:
            Fm.State.Channels[ChannelIndexScope102].State.Operators[OperatorIndex].Rates[FM_OPERATOR_ENVELOPE_MODE_SUSTAIN] := Word(Data and $1F);
          $80 div $10:
            FMOperatorSetSustainLevelAndReleaseRate(Fm.State.Channels[ChannelIndexScope102].State.Operators[OperatorIndex], ((Data shr 4) and $F), (Data and $F));
          $90 div $10:
            FMOperatorSetSSGEG(Fm.State.Channels[ChannelIndexScope102].State.Operators[OperatorIndex], Data);
        end;
      end
      else
      begin
        case (Fm.State.Address div 4) of
          $A0 div 4:
            begin
              repeat
                Frequency := Data or Cardinal(Fm.State.CachedUpperFrequencyBits shl 8);
                if ChannelIndexScope102 = 2 then
                begin
                  Fm.State.Channel3Metadata.Frequencies[3] := Word(Frequency);
                  if Fm.State.Channel3Metadata.PerOperatorFrequenciesEnabled <> 0 then
                  begin
                    FMPhaseSetFrequency(Fm.State.Channels[2].State.Operators[3].Phase, Fm.State.LFO.PhaseModulation, Fm.State.Channels[2].State.PhaseModulationSensitivity, Frequency);
                    Break;
                  end;
                end;
                FMChannelSetFrequencies(Fm.State.Channels[ChannelIndexScope102].State, Fm.State.LFO.PhaseModulation, Frequency);
              until True;
            end;
          $A4 div 4:
            begin
              Fm.State.CachedUpperFrequencyBits := Byte(Data and $3F);
            end;
          $A8 div 4:
            begin
              if Fm.State.Port = 0 then
              begin
                OperatorIndexScope104 := Cardinal(OPERATOR_MAPPINGS[SlotIndex]);
                FrequencyScope105 := Data or Cardinal(Fm.State.CachedUpperFrequencyBitsFM3MultiFrequency shl 8);
                Fm.State.Channel3Metadata.Frequencies[OperatorIndexScope104] := Word(FrequencyScope105);
                if Fm.State.Channel3Metadata.PerOperatorFrequenciesEnabled <> 0 then
                  FMPhaseSetFrequency(Fm.State.Channels[2].State.Operators[OperatorIndexScope104].Phase, Fm.State.LFO.PhaseModulation, Fm.State.Channels[2].State.PhaseModulationSensitivity, FrequencyScope105);
              end;
            end;
          $AC div 4:
            begin
              Fm.State.CachedUpperFrequencyBitsFM3MultiFrequency := Byte(Data and $3F);
            end;
          $B0 div 4:
            begin
              FMChannelSetFeedbackAndAlgorithm(Fm.State.Channels[ChannelIndexScope102].State, ((Data shr 3) and 7), (Data and 7));
            end;
          $B4 div 4:
            begin
              Fm.State.Channels[ChannelIndexScope102].PanLeft := Ord((Data and $80) <> 0);
              Fm.State.Channels[ChannelIndexScope102].PanRight := Ord((Data and $40) <> 0);
              FMChannelSetModulationSensitivity(Fm.State.Channels[ChannelIndexScope102].State, Fm.State.LFO.PhaseModulation, ((Data shr 4) and 3), (Data and 7));
            end;
        end;
      end;
    end;
  end;
end;

function GetFinalSample(var Fm: TFM; Sample: Integer; Enabled: Byte): Integer;
begin
  var Offset: Integer;
  var Temp147: Integer;
  var Temp148: Integer;
  if Fm.Configuration.LadderEffectDisabled <> 0 then
    Offset := 0
  else
  begin
    if Sample < 0 then
    begin
      Inc(Sample);
      Offset := -4;
    end
    else
      Offset := 4;
  end;
  if Enabled = 0 then
    Sample := 0;
  if Fm.State.DacTest <> 0 then
  begin
    Sample := Integer(Sample * 4);
    if $FF < Sample then
      Temp148 := $FF
    else
      Temp148 := Sample;
    if -$FF > Temp148 then
      Temp147 := -$FF
    else
    begin
      if $FF < Sample then
        Temp147 := $FF
      else
        Temp147 := Sample;
    end;
    Sample := Temp147;
  end
  else
    Sample := Integer(Sample + Offset);
  Result := Integer((Sample * (1 shl (16 - 9))) div 8);
end;

function FMToNativeSigned(Value: Cardinal): Integer;
begin
  Exit(Integer(Sub32(Cardinal(Integer(Value)) and Sub32(Cardinal(1) shl (9 - 1), 1), Cardinal(Integer(Value)) and (Cardinal(1) shl (9 - 1)))));
end;

procedure FMOutputSamples(var Fm: TFM; var SampleBuffer: array of SmallInt);
begin
  var PanLeft: Byte;
  var PanRight: Byte;
  var IsDac: Byte;
  var Temp158: Integer;
  var ChannelDisabled: Byte;
  var FmSample: Integer;
  var Sample: Integer;

  var DacSample: Integer := FMToNativeSigned(Fm.State.DacSample xor $100);
  if Odd(Length(SampleBuffer)) then
    raise EArgumentException.Create('FM output requires complete stereo frames');

  for var FrameIndex := 0 to Length(SampleBuffer) div 2 - 1 do
  begin
    var SampleIndex := FrameIndex * 2;
    if FMLFOAdvance(Fm.State.LFO) <> 0 then
    begin
      for var ModulationChannelIndex := Low(Fm.State.Channels) to High(Fm.State.Channels) do
      begin
        FMChannelSetPhaseModulation(Fm.State.Channels[ModulationChannelIndex].State, Fm.State.LFO.PhaseModulation);
      end;
    end;
    for var ChannelIndex := 0 to High(Fm.State.Channels) do
    begin
      PanLeft := Fm.State.Channels[ChannelIndex].PanLeft;
      PanRight := Fm.State.Channels[ChannelIndex].PanRight;
      Temp158 := Ord((ChannelIndex = 5) and (Fm.State.DacEnabled <> 0));
      IsDac := Byte(Ord((Temp158 <> 0) or (Fm.State.DacTest <> 0)));
      if IsDac <> 0 then
        ChannelDisabled := Fm.Configuration.DacChannelDisabled
      else
        ChannelDisabled := Fm.Configuration.FMChannelsDisabled[ChannelIndex];
      FmSample := FMToNativeSigned(FMChannelGetSample(Fm.State.Channels[ChannelIndex].State, Fm.State.LFO.AmplitudeModulation));
      if IsDac <> 0 then
        Sample := DacSample
      else
        Sample := FmSample;
      if ChannelDisabled = 0 then
      begin
        var LeftSample := GetFinalSample(Fm, Sample, PanLeft);
        var RightSample := LeftSample;
        if PanLeft <> PanRight then
          RightSample := GetFinalSample(Fm, Sample, PanRight);
        SampleBuffer[SampleIndex] := SmallInt(SampleBuffer[SampleIndex] + LeftSample);
        SampleBuffer[SampleIndex + 1] := SmallInt(SampleBuffer[SampleIndex + 1] + RightSample);
      end;
    end;
    for var TimerIndex := 0 to High(Fm.State.Timers) do
    begin
      // Register $27 LOAD starts/stops the counter; ENABLE only gates
      // the overflow flag. Stopped timers must not run or trigger CSM.
      if Fm.State.CachedAddress27 and (1 shl TimerIndex) = 0 then
        Continue;
      Dec(Fm.State.Timers[TimerIndex].Counter);
      if Fm.State.Timers[TimerIndex].Counter = 0 then
      begin
        if Fm.State.Timers[TimerIndex].Enabled <> 0 then
          Fm.State.Status := Byte(Fm.State.Status or 1 shl TimerIndex);
        Fm.State.Timers[TimerIndex].Counter := Fm.State.Timers[TimerIndex].Value;
        if (Fm.State.Channel3Metadata.CsmModeEnabled <> 0) and (TimerIndex = 0) then
        begin
          for var OperatorIndex := 0 to High(Fm.State.Channels[2].State.Operators) do
          begin
            FMOperatorSetKeyOn(Fm.State.Channels[2].State.Operators[OperatorIndex], 1);
            FMOperatorSetKeyOn(Fm.State.Channels[2].State.Operators[OperatorIndex], 0);
          end;
        end;
      end;
    end;
  end;
end;

procedure FMAdvanceBusy(var Fm: TFM; Cycles: Cardinal);
begin
  if Fm.State.BusyFlagCounter > Cycles then
    Dec(Fm.State.BusyFlagCounter, Cycles)
  else
  begin
    Fm.State.BusyFlagCounter := 0;
    Fm.State.Status := Fm.State.Status and $7F;
  end;
end;

function FMUpdate(var Fm: TFM; CyclesToDo: Cardinal; FmAudioToBeGenerated: TFMAudioCallback; UserData: Pointer): Cardinal;
begin
  var TotalFrames: Cardinal := Cardinal(Add32(Fm.State.LeftoverCycles, CyclesToDo) div Cardinal(YM2612_CLOCKS_PER_SAMPLE));
  Fm.State.LeftoverCycles := Byte(Add32(Fm.State.LeftoverCycles, CyclesToDo) mod Cardinal(YM2612_CLOCKS_PER_SAMPLE));
  if TotalFrames <> 0 then
    FmAudioToBeGenerated(UserData, TotalFrames);
  if Fm.State.BusyFlagCounter <> 0 then
    FMAdvanceBusy(Fm, CyclesToDo);
  Result := Cardinal(Fm.State.Status);
end;

end.

