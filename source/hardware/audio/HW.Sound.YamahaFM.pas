unit HW.Sound.YamahaFM;

interface

uses
  HW.Arithmetic;

type
  TFMPhase = record
    Position: Cardinal;
    Step: Cardinal;
    FNumberAndBlock: Word;
    KeyCode: Word;
    Detune: Word;
    Multiplier: Word;
  end;

  TFMSSGEnvelope = record
    Enabled: Byte;
    Attack: Byte;
    Alternate: Byte;
    Hold: Byte;
    Invert: Byte;
  end;

  TFMOperator = record
    Phase: TFMPhase;
    CountDown: Word;
    CycleCounter: Word;
    DeltaIndex: Word;
    Attenuation: Word;
    TotalLevel: Word;
    SustainLevel: Word;
    KeyScale: Byte;
    Rates: array[0..3] of Word;
    EnvelopeMode: Integer;
    KeyOn: Byte;
    AmplitudeModulationOn: Byte;
    SSGEg: TFMSSGEnvelope;
  end;

  TFMChannel = record
    Operators: array[0..3] of TFMOperator;
    FeedbackDivisor: Byte;
    Algorithm: Word;
    Operator1PreviousSamples: array[0..1] of Word;
    AmplitudeModulationShift: Byte;
    PhaseModulationSensitivity: Byte;
  end;

const
  FM_OPERATOR_ENVELOPE_MODE_ATTACK = 0;
  FM_OPERATOR_ENVELOPE_MODE_DECAY = 1;
  FM_OPERATOR_ENVELOPE_MODE_SUSTAIN = 2;
  FM_OPERATOR_ENVELOPE_MODE_RELEASE = 3;

const
  LOGARITHMIC_ATTENUATION_SINE_TABLE: array[0..255] of Word = (
    $859, $6C3, $607, $58B, $52E, $4E4, $4A6, $471, $443, $41A, $3F5, $3D3, $3B5, $398, $37E, $365,
    $34E, $339, $324, $311, $2FF, $2ED, $2DC, $2CD, $2BD, $2AF, $2A0, $293, $286, $279, $26D, $261,
    $256, $24B, $240, $236, $22C, $222, $218, $20F, $206, $1FD, $1F5, $1EC, $1E4, $1DC, $1D4, $1CD,
    $1C5, $1BE, $1B7, $1B0, $1A9, $1A2, $19B, $195, $18F, $188, $182, $17C, $177, $171, $16B, $166,
    $160, $15B, $155, $150, $14B, $146, $141, $13C, $137, $133, $12E, $129, $125, $121, $11C, $118,
    $114, $10F, $10B, $107, $103, $0FF, $0FB, $0F8, $0F4, $0F0, $0EC, $0E9, $0E5, $0E2, $0DE, $0DB,
    $0D7, $0D4, $0D1, $0CD, $0CA, $0C7, $0C4, $0C1, $0BE, $0BB, $0B8, $0B5, $0B2, $0AF, $0AC, $0A9,
    $0A7, $0A4, $0A1, $09F, $09C, $099, $097, $094, $092, $08F, $08D, $08A, $088, $086, $083, $081,
    $07F, $07D, $07A, $078, $076, $074, $072, $070, $06E, $06C, $06A, $068, $066, $064, $062, $060,
    $05E, $05C, $05B, $059, $057, $055, $053, $052, $050, $04E, $04D, $04B, $04A, $048, $046, $045,
    $043, $042, $040, $03F, $03E, $03C, $03B, $039, $038, $037, $035, $034, $033, $031, $030, $02F,
    $02E, $02D, $02B, $02A, $029, $028, $027, $026, $025, $024, $023, $022, $021, $020, $01F, $01E,
    $01D, $01C, $01B, $01A, $019, $018, $017, $017, $016, $015, $014, $014, $013, $012, $011, $011,
    $010, $00F, $00F, $00E, $00D, $00D, $00C, $00C, $00B, $00A, $00A, $009, $009, $008, $008, $007,
    $007, $007, $006, $006, $005, $005, $005, $004, $004, $004, $003, $003, $003, $002, $002, $002,
    $002, $001, $001, $001, $001, $001, $001, $001, $000, $000, $000, $000, $000, $000, $000, $000);

const
  POWER_TABLE: array[0..255] of Word = (
    $7FA, $7F5, $7EF, $7EA, $7E4, $7DF, $7DA, $7D4, $7CF, $7C9, $7C4, $7BF, $7B9, $7B4, $7AE, $7A9,
    $7A4, $79F, $799, $794, $78F, $78A, $784, $77F, $77A, $775, $770, $76A, $765, $760, $75B, $756,
    $751, $74C, $747, $742, $73D, $738, $733, $72E, $729, $724, $71F, $71A, $715, $710, $70B, $706,
    $702, $6FD, $6F8, $6F3, $6EE, $6E9, $6E5, $6E0, $6DB, $6D6, $6D2, $6CD, $6C8, $6C4, $6BF, $6BA,
    $6B5, $6B1, $6AC, $6A8, $6A3, $69E, $69A, $695, $691, $68C, $688, $683, $67F, $67A, $676, $671,
    $66D, $668, $664, $65F, $65B, $657, $652, $64E, $649, $645, $641, $63C, $638, $634, $630, $62B,
    $627, $623, $61E, $61A, $616, $612, $60E, $609, $605, $601, $5FD, $5F9, $5F5, $5F0, $5EC, $5E8,
    $5E4, $5E0, $5DC, $5D8, $5D4, $5D0, $5CC, $5C8, $5C4, $5C0, $5BC, $5B8, $5B4, $5B0, $5AC, $5A8,
    $5A4, $5A0, $59C, $599, $595, $591, $58D, $589, $585, $581, $57E, $57A, $576, $572, $56F, $56B,
    $567, $563, $560, $55C, $558, $554, $551, $54D, $549, $546, $542, $53E, $53B, $537, $534, $530,
    $52C, $529, $525, $522, $51E, $51B, $517, $514, $510, $50C, $509, $506, $502, $4FF, $4FB, $4F8,
    $4F4, $4F1, $4ED, $4EA, $4E7, $4E3, $4E0, $4DC, $4D9, $4D6, $4D2, $4CF, $4CC, $4C8, $4C5, $4C2,
    $4BE, $4BB, $4B8, $4B5, $4B1, $4AE, $4AB, $4A8, $4A4, $4A1, $49E, $49B, $498, $494, $491, $48E,
    $48B, $488, $485, $482, $47E, $47B, $478, $475, $472, $46F, $46C, $469, $466, $463, $460, $45D,
    $45A, $457, $454, $451, $44E, $44B, $448, $445, $442, $43F, $43C, $439, $436, $433, $430, $42D,
    $42A, $428, $425, $422, $41F, $41C, $419, $416, $414, $411, $40E, $40B, $408, $406, $403, $400);

function RecalculatePhaseStep(var Phase: TFMPhase; Modulation: Cardinal; ModulationSensitivity: Cardinal): Cardinal;

procedure FMPhaseInitialise(var Phase: TFMPhase);

procedure FMPhaseSetFrequency(var Phase: TFMPhase; Modulation: Cardinal; Sensitivity: Cardinal; FNumberAndBlock: Cardinal);

procedure FMPhaseSetDetuneAndMultiplier(var Phase: TFMPhase; Modulation: Cardinal; Sensitivity: Cardinal; Detune: Cardinal; Multiplier: Cardinal);

procedure FMPhaseSetModulationAndSensitivity(var Phase: TFMPhase; Modulation: Cardinal; Sensitivity: Cardinal);

function GetSSGEGCorrectedAttenuation(var State: TFMOperator; DisableInversion: Byte): Cardinal; inline;

function CalculateRate(var State: TFMOperator): Cardinal; inline;

procedure EnterAttackMode(var State: TFMOperator);

function InversePow2(Value: Cardinal): Cardinal; inline;

procedure FMOperatorInitialise(var State: TFMOperator);

procedure FMOperatorSetKeyOn(var State: TFMOperator; KeyOn: Byte);

procedure FMOperatorSetSSGEG(var State: TFMOperator; SSGEg: Cardinal);

procedure FMOperatorSetTotalLevel(var State: TFMOperator; TotalLevel: Cardinal);

procedure FMOperatorSetKeyScaleAndAttackRate(var State: TFMOperator; KeyScale: Cardinal; AttackRate: Cardinal);

procedure FMOperatorSetSustainLevelAndReleaseRate(var State: TFMOperator; SustainLevel: Cardinal; ReleaseRate: Cardinal);

function GetEnvelopeDelta(var State: TFMOperator): Cardinal;

procedure UpdateEnvelopeSSGEG(var State: TFMOperator);

procedure UpdateEnvelopeADSR(var State: TFMOperator);

function GetEnvelopeAttenuation(var State: TFMOperator; AmplitudeModulation: Cardinal; AmplitudeModulationShift: Cardinal): Cardinal; inline;

function UpdateEnvelope(var State: TFMOperator; AmplitudeModulation: Cardinal; AmplitudeModulationShift: Cardinal): Cardinal;

function FMOperatorProcess(var State: TFMOperator; AmplitudeModulation: Cardinal; AmplitudeModulationShift: Cardinal; PhaseModulation: Cardinal): Cardinal;

function ComputeFeedbackDivisor(Value: Cardinal): Cardinal;

procedure SetAmplitudeModulation(var State: TFMChannel; AmplitudeModulation: Cardinal);

procedure FMChannelInitialise(var State: TFMChannel);

procedure FMChannelSetFrequencies(var Channel: TFMChannel; Modulation: Cardinal; FNumberAndBlock: Cardinal);

procedure FMChannelSetFeedbackAndAlgorithm(var Channel: TFMChannel; Feedback: Cardinal; Algorithm: Cardinal);

procedure FMChannelSetPhaseModulationAndSensitivity(var Channel: TFMChannel; PhaseModulation: Cardinal; PhaseModulationSensitivity: Cardinal);

procedure FMChannelSetModulationSensitivity(var Channel: TFMChannel; PhaseModulation: Cardinal; Amplitude: Cardinal; Phase: Cardinal);

procedure FMChannelSetPhaseModulation(var Channel: TFMChannel; PhaseModulation: Cardinal);

function FMChannelMixSamples(A: Cardinal; B: Cardinal): Cardinal; inline;

function FMChannelGetSample(var Channel: TFMChannel; AmplitudeModulation: Cardinal): Cardinal;

implementation

function RecalculatePhaseStep(var Phase: TFMPhase; Modulation: Cardinal; ModulationSensitivity: Cardinal): Cardinal;
const
  KEY_CODES: array[0..15] of Cardinal = (0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 3, 3, 3, 3, 3, 3);
  DETUNE_LOOKUP: array[0..7] of array[0..3] of array[0..3] of Cardinal = (((0, 0, 1, 2), (0, 0, 1, 2), (0, 0, 1, 2), (0, 0, 1, 2)), ((0, 1, 2, 2), (0, 1, 2, 3), (0, 1, 2, 3), (0, 1, 2, 3)), ((0, 1, 2, 4), (0, 1, 3, 4), (0, 1, 3, 4), (0, 1, 3, 5)), ((0, 2, 4, 5), (0, 2, 4, 6), (0, 2, 4, 6), (0, 2, 5, 7)), ((0, 2, 5, 8), (0, 3, 6, 8), (0, 3, 6, 9), (0, 3, 7, 10)), ((0, 4, 8, 11), (0, 4, 8, 12), (0, 4, 9, 13), (0, 5, 10, 14)), ((0, 5, 11, 16), (0, 6, 12, 17), (0, 6, 13, 19), (0, 7, 14, 20)), ((0, 8, 16, 22), (0, 8, 16, 22), (0, 8, 16, 22), (0, 8, 16, 22)));
  LFO_SHIFT_LOOKUP: array[0..7] of array[0..7] of array[0..1] of Byte = (((7, 7), (7, 7), (7, 7), (7, 7), (7, 7), (7, 7), (7, 7), (7, 7)), ((7, 7), (7, 7), (7, 7), (7, 7), (7, 2), (7, 2), (7, 2), (7, 2)), ((7, 7), (7, 7), (7, 7), (7, 2), (7, 2), (7, 2), (1, 7), (1, 7)), ((7, 7), (7, 7), (7, 2), (7, 2), (1, 7), (1, 7), (1, 2), (1, 2)), ((7, 7), (7, 7), (7, 2), (1, 7), (1, 7), (1, 7), (1, 2), (0, 7)), ((7, 7), (7, 7), (1, 7), (1, 2), (0, 7), (0, 7), (0, 2), (0, 1)), ((7, 7), (7, 7), (1, 7), (1, 2), (0, 7), (0, 7), (0, 2), (0, 1)), ((7, 7), (7, 7), (1, 7), (1, 2), (0, 7), (0, 7), (0, 2), (0, 1)));
begin
  var Block: Cardinal := Cardinal(ArithmeticShiftRight(Phase.FNumberAndBlock, 11) and 7);
  var FNumber: Cardinal := Phase.FNumberAndBlock and $7FF;
  var Detune: Cardinal := Cardinal(DETUNE_LOOKUP[Block][KEY_CODES[(FNumber shr 7)]][(Phase.Detune mod Length(DETUNE_LOOKUP[0][0]))]);
  var PhaseModulationIsNegativeLobe: Byte := Ord((Modulation and $10) <> 0);
  var PhaseModulationIsMirroredSizeOfLobe: Byte := Ord((Modulation and 8) <> 0);
  var Temp39: Integer;
  if PhaseModulationIsMirroredSizeOfLobe <> 0 then
    Temp39 := 7
  else
    Temp39 := 0;
  var PhaseModulationAbsoluteQuadrant: Cardinal := (Modulation and 7) xor Cardinal(Temp39);
  var FNumberUpperNybbles: Cardinal := FNumber shr 4;
  var Shifts := LFO_SHIFT_LOOKUP[ModulationSensitivity][PhaseModulationAbsoluteQuadrant];
  var Step: Cardinal := Add32(FNumberUpperNybbles shr Shifts[0], FNumberUpperNybbles shr Shifts[1]);
  if ModulationSensitivity > 5 then
    Step := Step shl (Sub32(ModulationSensitivity, 5));
  Step := Step shr 2;
  if PhaseModulationIsNegativeLobe <> 0 then
    Step := Sub32(0, Step);
  Step := Add32(Step, FNumber shl 1);
  Step := Step and $FFF;
  Step := Step shl Block;
  Step := Step shr 1;
  Step := Step shr 1;
  if (Phase.Detune and 4) <> 0 then
    Step := Sub32(Step, Detune)
  else
    Step := Add32(Step, Detune);
  Step := Step and $1FFFF;
  Step := Mul32(Step, Phase.Multiplier);
  Result := Cardinal(Step div 2);
end;

procedure FMPhaseInitialise(var Phase: TFMPhase);
begin
  FMPhaseSetFrequency(Phase, 0, 0, 0);
  FMPhaseSetDetuneAndMultiplier(Phase, 0, 0, 0, 0);
  Phase.Position := 0;
end;

procedure FMPhaseSetFrequency(var Phase: TFMPhase; Modulation: Cardinal; Sensitivity: Cardinal; FNumberAndBlock: Cardinal);
begin
  Phase.FNumberAndBlock := Word(FNumberAndBlock);
  Phase.KeyCode := Word(FNumberAndBlock shr 9);
  Phase.Step := RecalculatePhaseStep(Phase, Modulation, Sensitivity);
end;

procedure FMPhaseSetDetuneAndMultiplier(var Phase: TFMPhase; Modulation: Cardinal; Sensitivity: Cardinal; Detune: Cardinal; Multiplier: Cardinal);
begin
  Phase.Detune := Word(Detune);
  if Multiplier = 0 then
    Phase.Multiplier := Word(1)
  else
    Phase.Multiplier := Word(Mul32(Multiplier, 2));
  Phase.Step := RecalculatePhaseStep(Phase, Modulation, Sensitivity);
end;

procedure FMPhaseSetModulationAndSensitivity(var Phase: TFMPhase; Modulation: Cardinal; Sensitivity: Cardinal);
begin
  Phase.Step := RecalculatePhaseStep(Phase, Modulation, Sensitivity);
end;

function GetSSGEGCorrectedAttenuation(var State: TFMOperator; DisableInversion: Byte): Cardinal;
begin
  var Value: Integer := Ord(((DisableInversion = 0)) and (State.SSGEg.Enabled <> 0));
  if (Value <> 0) and (State.SSGEg.Invert <> State.SSGEg.Attack) then
    Exit(Cardinal(($200 - State.Attenuation) and $3FF))
  else
    Exit(Cardinal(State.Attenuation));
end;

function CalculateRate(var State: TFMOperator): Cardinal;
begin
  var Rate: Integer;
  if State.Rates[State.EnvelopeMode] = 0 then
    Exit(0);

  if $3F < Integer((State.Rates[State.EnvelopeMode] * 2) + ArithmeticShiftRight(State.Phase.KeyCode, State.KeyScale)) then
    Rate := $3F
  else
    Rate := (State.Rates[State.EnvelopeMode] * 2) + ArithmeticShiftRight(State.Phase.KeyCode, State.KeyScale);
  Result := Cardinal(Rate);
end;

procedure EnterAttackMode(var State: TFMOperator);
begin
  if State.KeyOn = 0 then
    Exit;

  State.EnvelopeMode := FM_OPERATOR_ENVELOPE_MODE_ATTACK;
  if CalculateRate(State) >= Cardinal($1F * 2) then
  begin
    State.EnvelopeMode := FM_OPERATOR_ENVELOPE_MODE_DECAY;
    State.Attenuation := 0;
  end;
end;

function InversePow2(Value: Cardinal): Cardinal;
begin
  var Whole: Cardinal := Value shr 8;
  var Fraction: Cardinal := Value and $FF;
  // A Word shifted by two is always non-negative. Preserve the explicit
  // >=32 case instead of relying on the host's masked shift count.
  if Whole >= 32 then
    Exit(0);
  Result := (Cardinal(POWER_TABLE[Fraction]) shl 2) shr Whole;
end;

procedure FMOperatorInitialise(var State: TFMOperator);
begin
  FMPhaseInitialise(State.Phase);
  State.CountDown := 1;
  State.CycleCounter := 0;
  State.DeltaIndex := 0;
  State.Attenuation := $3FF;
  FMOperatorSetSSGEG(State, 0);
  FMOperatorSetTotalLevel(State, $7F);
  FMOperatorSetKeyScaleAndAttackRate(State, 0, 0);
  State.Rates[FM_OPERATOR_ENVELOPE_MODE_DECAY] := 0;
  State.Rates[FM_OPERATOR_ENVELOPE_MODE_SUSTAIN] := 0;
  FMOperatorSetSustainLevelAndReleaseRate(State, 0, 0);
  State.AmplitudeModulationOn := 0;
  State.EnvelopeMode := FM_OPERATOR_ENVELOPE_MODE_RELEASE;
  State.KeyOn := 0;
end;

procedure FMOperatorSetKeyOn(var State: TFMOperator; KeyOn: Byte);
begin
  if State.KeyOn = KeyOn then
    Exit;

  State.KeyOn := KeyOn;
  if KeyOn <> 0 then
  begin
    EnterAttackMode(State);
    State.Phase.Position := 0;
  end
  else
  begin
    State.EnvelopeMode := FM_OPERATOR_ENVELOPE_MODE_RELEASE;
    State.Attenuation := Word(GetSSGEGCorrectedAttenuation(State, 0));
    State.SSGEg.Invert := 0;
  end;
end;

procedure FMOperatorSetSSGEG(var State: TFMOperator; SSGEg: Cardinal);
begin
  State.SSGEg.Enabled := Ord((SSGEg and $8) <> 0);
  var Temp48: Integer := Ord(((SSGEg and $4) <> 0) and (State.SSGEg.Enabled <> 0));
  State.SSGEg.Attack := Byte(Temp48);
  var Temp49: Integer := Ord(((SSGEg and $2) <> 0) and (State.SSGEg.Enabled <> 0));
  State.SSGEg.Alternate := Byte(Temp49);
  var Temp50: Integer := Ord(((SSGEg and 1) <> 0) and (State.SSGEg.Enabled <> 0));
  State.SSGEg.Hold := Byte(Temp50);
end;

procedure FMOperatorSetTotalLevel(var State: TFMOperator; TotalLevel: Cardinal);
begin
  State.TotalLevel := Word(TotalLevel shl 3);
end;

procedure FMOperatorSetKeyScaleAndAttackRate(var State: TFMOperator; KeyScale: Cardinal; AttackRate: Cardinal);
begin
  State.KeyScale := Byte(Sub32(3, KeyScale));
  State.Rates[FM_OPERATOR_ENVELOPE_MODE_ATTACK] := Word(AttackRate);
end;

procedure FMOperatorSetSustainLevelAndReleaseRate(var State: TFMOperator; SustainLevel: Cardinal; ReleaseRate: Cardinal);
begin
  if SustainLevel = $F then
    State.SustainLevel := Word($3E0)
  else
    State.SustainLevel := Word(Mul32(SustainLevel, $20));
  State.Rates[FM_OPERATOR_ENVELOPE_MODE_RELEASE] := Word((ReleaseRate shl 1) or 1);
end;

function GetEnvelopeDelta(var State: TFMOperator): Cardinal;
const
  DELTAS: array[0..63] of array[0..7] of Cardinal = (
    (0, 0, 0, 0, 0, 0, 0, 0), (0, 0, 0, 0, 0, 0, 0, 0), (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 0, 1, 0, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 0, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (0, 1, 0, 1, 0, 1, 0, 1), (0, 1, 0, 1, 1, 1, 0, 1), (0, 1, 1, 1, 0, 1, 1, 1), (0, 1, 1, 1, 1, 1, 1, 1),
    (1, 1, 1, 1, 1, 1, 1, 1), (1, 1, 1, 2, 1, 1, 1, 2), (1, 2, 1, 2, 1, 2, 1, 2), (1, 2, 2, 2, 1, 2, 2, 2),
    (2, 2, 2, 2, 2, 2, 2, 2), (2, 2, 2, 3, 2, 2, 2, 3), (2, 3, 2, 3, 2, 3, 2, 3), (2, 3, 3, 3, 2, 3, 3, 3),
    (3, 3, 3, 3, 3, 3, 3, 3), (3, 3, 3, 4, 3, 3, 3, 4), (3, 4, 3, 4, 3, 4, 3, 4), (3, 4, 4, 4, 3, 4, 4, 4),
    (4, 4, 4, 4, 4, 4, 4, 4), (4, 4, 4, 4, 4, 4, 4, 4), (4, 4, 4, 4, 4, 4, 4, 4), (4, 4, 4, 4, 4, 4, 4, 4));
begin
  var Rate: Cardinal;
  Dec(State.CountDown);
  if State.CountDown = 0 then
  begin
    Rate := CalculateRate(State);
    State.CountDown := 3;
    var CycleCounter := State.CycleCounter;
    State.CycleCounter := (State.CycleCounter + 1) and $FFFF;
    var Value: Integer;
    if 11 > Cardinal(Rate div 4) then
      Value := 11
    else
      Value := Rate div 4;
    if Integer(CycleCounter and ((1 shl (Sub32(Value, Rate div 4))) - 1)) = 0 then
    begin
      var DeltaIndex := State.DeltaIndex;
      State.DeltaIndex := (State.DeltaIndex + 1) and $FFFF;
      Exit(Cardinal(DELTAS[Rate][(DeltaIndex mod Length(DELTAS[Rate]))]));
    end;
  end;
  Result := 0;
end;

procedure UpdateEnvelopeSSGEG(var State: TFMOperator);
begin
  if (State.SSGEg.Enabled <> 0) and (State.Attenuation >= $200) then
  begin
    if State.SSGEg.Alternate <> 0 then
    begin
      if State.SSGEg.Hold <> 0 then
        State.SSGEg.Invert := Byte(1)
      else
        State.SSGEg.Invert := Byte(Ord((State.SSGEg.Invert = 0)));
    end
    else
    begin
      if State.SSGEg.Hold = 0 then
        State.Phase.Position := 0;
    end;
    if State.SSGEg.Hold = 0 then
      EnterAttackMode(State);
  end;
end;

procedure UpdateEnvelopeADSR(var State: TFMOperator);
begin
  var Delta: Cardinal := GetEnvelopeDelta(State);
  var SSGEg: Integer;
  if State.SSGEg.Enabled <> 0 then
    SSGEg := $200
  else
    SSGEg := $3F0;
  var EndEnvelope: Byte := Ord(State.Attenuation >= SSGEg);
  case State.EnvelopeMode of
    FM_OPERATOR_ENVELOPE_MODE_ATTACK:
      begin
        repeat
          if State.Attenuation = 0 then
          begin
            State.EnvelopeMode := FM_OPERATOR_ENVELOPE_MODE_DECAY;
            Break;
          end;

          if Delta <> 0 then
          begin
            State.Attenuation := Word(State.Attenuation + (((not Cardinal(State.Attenuation)) shl (Sub32(Delta, 1))) shr 4));
            Assert(State.Attenuation <= $3FF);
          end;
        until True;
      end;
    FM_OPERATOR_ENVELOPE_MODE_DECAY:
      begin
        repeat
          if State.Attenuation >= State.SustainLevel then
          begin
            State.EnvelopeMode := FM_OPERATOR_ENVELOPE_MODE_SUSTAIN;
            Break;
          end;

          if Ord((Delta <> 0) and ((EndEnvelope = 0))) <> 0 then
          begin
            var Temp2: Integer;
            if State.SSGEg.Enabled <> 0 then
              Temp2 := 2
            else
              Temp2 := 0;
            State.Attenuation := Word(State.Attenuation + (1 shl (Add32(Sub32(Delta, 1), Temp2))));
            Assert(State.Attenuation <= $3FF);
          end;
          var Temp1 := Ord(EndEnvelope <> 0);
          if Temp1 <> 0 then
          begin
            var Temp3 := Ord((State.KeyOn <> 0) and (State.SSGEg.Hold <> 0));
            var Temp4 := Ord((Temp3 <> 0) and (State.SSGEg.Alternate <> State.SSGEg.Attack));
            Temp1 := Ord((Temp4 = 0));
          end;
          if Temp1 <> 0 then
          begin
            State.EnvelopeMode := FM_OPERATOR_ENVELOPE_MODE_RELEASE;
            State.Attenuation := $3FF;
          end;
        until True;
      end;
    FM_OPERATOR_ENVELOPE_MODE_SUSTAIN, FM_OPERATOR_ENVELOPE_MODE_RELEASE:
      begin
        if Ord((Delta <> 0) and ((EndEnvelope = 0))) <> 0 then
        begin
          var Temp1: Integer;
          if State.SSGEg.Enabled <> 0 then
            Temp1 := 2
          else
            Temp1 := 0;
          State.Attenuation := Word(State.Attenuation + (1 shl (Add32(Sub32(Delta, 1), Temp1))));
          Assert(State.Attenuation <= $3FF);
        end;
        var Temp3 := Ord(EndEnvelope <> 0);
        if Temp3 <> 0 then
        begin
          var Temp4 := Ord((State.KeyOn <> 0) and (State.SSGEg.Hold <> 0));
          var Temp5 := Ord((Temp4 <> 0) and (State.SSGEg.Alternate <> State.SSGEg.Attack));
          Temp3 := Ord((Temp5 = 0));
        end;
        if Temp3 <> 0 then
        begin
          State.EnvelopeMode := FM_OPERATOR_ENVELOPE_MODE_RELEASE;
          State.Attenuation := $3FF;
        end;
      end;
  end;
end;

function GetEnvelopeAttenuation(var State: TFMOperator; AmplitudeModulation: Cardinal; AmplitudeModulationShift: Cardinal): Cardinal;
begin
  var Temp: Integer;
  var FinalAmplitudeModulation: Cardinal;
  if State.AmplitudeModulationOn <> 0 then
    FinalAmplitudeModulation := AmplitudeModulation shr AmplitudeModulationShift
  else
    FinalAmplitudeModulation := 0;
  var Attenuation: Cardinal := Add32(Add32(GetSSGEGCorrectedAttenuation(State, Ord((State.KeyOn = 0))), FinalAmplitudeModulation), State.TotalLevel);
  if $3FF < Attenuation then
    Temp := $3FF
  else
    Temp := Attenuation;
  Result := Cardinal(Temp);
end;

function UpdateEnvelope(var State: TFMOperator; AmplitudeModulation: Cardinal; AmplitudeModulationShift: Cardinal): Cardinal;
begin
  UpdateEnvelopeSSGEG(State);
  UpdateEnvelopeADSR(State);
  Result := GetEnvelopeAttenuation(State, AmplitudeModulation, AmplitudeModulationShift);
end;

function FMOperatorProcess(var State: TFMOperator; AmplitudeModulation: Cardinal; AmplitudeModulationShift: Cardinal; PhaseModulation: Cardinal): Cardinal;
begin
  var Temp: Integer;
  State.Phase.Position := Add32(State.Phase.Position, State.Phase.Step);
  var Phase: Cardinal := State.Phase.Position shr 10;
  var Attenuation: Cardinal := UpdateEnvelope(State, AmplitudeModulation, AmplitudeModulationShift);
  var ModulatedPhase: Cardinal := Add32(Phase, PhaseModulation div 2) and $3FF;
  var PhaseIsInNegativeWave: Byte := Ord((ModulatedPhase and $200) <> 0);
  var PhaseIsInMirroredHalfOfWave: Byte := Ord((ModulatedPhase and $100) <> 0);
  if PhaseIsInMirroredHalfOfWave <> 0 then
    Temp := $FF
  else
    Temp := 0;
  var QuarterPhase: Cardinal := (ModulatedPhase and $FF) xor Cardinal(Temp);
  var PhaseAsAttenuation: Cardinal := LOGARITHMIC_ATTENUATION_SINE_TABLE[QuarterPhase];
  var CombinedAttenuation: Cardinal := Add32(PhaseAsAttenuation, Attenuation shl 2);
  var SampleAbsolute: Cardinal := InversePow2(CombinedAttenuation);
  var Sample: Cardinal;
  if PhaseIsInNegativeWave <> 0 then
    Sample := Sub32(0, SampleAbsolute)
  else
    Sample := SampleAbsolute;
  Result := Sample;
end;

function ComputeFeedbackDivisor(Value: Cardinal): Cardinal;
begin
  Assert(Value <= 9);
  Result := Sub32(9, Value);
end;

procedure SetAmplitudeModulation(var State: TFMChannel; AmplitudeModulation: Cardinal);
begin
  State.AmplitudeModulationShift := Byte(ArithmeticShiftRight(7, AmplitudeModulation));
end;

procedure FMChannelInitialise(var State: TFMChannel);
begin
  for var i := 0 to High(State.Operators) do
  begin
    FMOperatorInitialise(State.Operators[i]);
  end;
  State.FeedbackDivisor := Byte(ComputeFeedbackDivisor(0));
  State.Algorithm := 0;
  for var i := 0 to High(State.Operator1PreviousSamples) do
  begin
    State.Operator1PreviousSamples[i] := 0;
  end;
  SetAmplitudeModulation(State, 0);
  State.PhaseModulationSensitivity := 0;
end;

procedure FMChannelSetFrequencies(var Channel: TFMChannel; Modulation: Cardinal; FNumberAndBlock: Cardinal);
begin
  for var i := 0 to High(Channel.Operators) do
  begin
    FMPhaseSetFrequency(Channel.Operators[i].Phase, Modulation, Channel.PhaseModulationSensitivity, FNumberAndBlock);
  end;
end;

procedure FMChannelSetFeedbackAndAlgorithm(var Channel: TFMChannel; Feedback: Cardinal; Algorithm: Cardinal);
begin
  Channel.FeedbackDivisor := Byte(ComputeFeedbackDivisor(Feedback));
  Channel.Algorithm := Word(Algorithm);
end;

procedure FMChannelSetPhaseModulationAndSensitivity(var Channel: TFMChannel; PhaseModulation: Cardinal; PhaseModulationSensitivity: Cardinal);
begin
  for var i := 0 to High(Channel.Operators) do
  begin
    FMPhaseSetModulationAndSensitivity(Channel.Operators[i].Phase, PhaseModulation, PhaseModulationSensitivity);
  end;
end;

procedure FMChannelSetModulationSensitivity(var Channel: TFMChannel; PhaseModulation: Cardinal; Amplitude: Cardinal; Phase: Cardinal);
begin
  SetAmplitudeModulation(Channel, Amplitude);
  Channel.PhaseModulationSensitivity := Byte(Phase);
  FMChannelSetPhaseModulationAndSensitivity(Channel, PhaseModulation, Phase);
end;

procedure FMChannelSetPhaseModulation(var Channel: TFMChannel; PhaseModulation: Cardinal);
begin
  FMChannelSetPhaseModulationAndSensitivity(Channel, PhaseModulation, Channel.PhaseModulationSensitivity);
end;

function FMChannelMixSamples(A: Cardinal; B: Cardinal): Cardinal;
begin
  var Sum: Cardinal := Add32(A, B);
  if (((A and B) and not Sum) and $100) <> 0 then
    Exit(Cardinal(0 - $100));

  if (((not A and not B) and Sum) and $100) <> 0 then
    Exit($FF);

  Result := Sum;
end;

function FMChannelGetSample(var Channel: TFMChannel; AmplitudeModulation: Cardinal): Cardinal;
begin
  var FeedbackModulation: Cardinal;
  var Operator1Sample: Cardinal;
  var Operator2Sample: Cardinal;
  var Operator3Sample: Cardinal;
  var Operator4Sample: Cardinal;
  var Sample: Cardinal;
  var AmplitudeModulationShift: Cardinal := Cardinal(Channel.AmplitudeModulationShift);

  if Cardinal(Channel.FeedbackDivisor) = ComputeFeedbackDivisor(0) then
    FeedbackModulation := 0
  else
  begin
    FeedbackModulation := Cardinal(ArithmeticShiftRight(Integer(Add32(Channel.Operator1PreviousSamples[0], Channel.Operator1PreviousSamples[1])), Channel.FeedbackDivisor));
    FeedbackModulation := Sub32(FeedbackModulation and Sub32(Cardinal(1) shl (15 - Channel.FeedbackDivisor), 1), FeedbackModulation and (Cardinal(1) shl (15 - Channel.FeedbackDivisor)));
  end;
  case Channel.Algorithm of
    0:
      begin
        Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
        Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, Operator1Sample);
        Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, Operator2Sample);
        Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, Operator3Sample);
        Sample := Operator4Sample shr (14 - 9);
      end;
    1:
      begin
        Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
        Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, 0);
        Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, (Add32(Operator1Sample, Operator2Sample)));
        Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, Operator3Sample);
        Sample := Operator4Sample shr (14 - 9);
      end;
    2:
      begin
        Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
        Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, 0);
        Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, Operator2Sample);
        Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, (Add32(Operator1Sample, Operator3Sample)));
        Sample := Operator4Sample shr (14 - 9);
      end;
    3:
      begin
        Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
        Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, Operator1Sample);
        Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, 0);
        Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, (Add32(Operator2Sample, Operator3Sample)));
        Sample := Operator4Sample shr (14 - 9);
      end;
    4:
      begin
        Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
        Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, Operator1Sample);
        Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, 0);
        Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, Operator3Sample);
        Sample := Operator2Sample shr (14 - 9);
        Sample := FMChannelMixSamples(Sample, (Operator4Sample shr (14 - 9)));
      end;
    5:
      begin
        Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
        Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, Operator1Sample);
        Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, Operator1Sample);
        Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, Operator1Sample);
        Sample := Operator2Sample shr (14 - 9);
        Sample := FMChannelMixSamples(Sample, (Operator3Sample shr (14 - 9)));
        Sample := FMChannelMixSamples(Sample, (Operator4Sample shr (14 - 9)));
      end;
    6:
      begin
        Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
        Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, Operator1Sample);
        Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, 0);
        Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, 0);
        Sample := Operator2Sample shr (14 - 9);
        Sample := FMChannelMixSamples(Sample, (Operator3Sample shr (14 - 9)));
        Sample := FMChannelMixSamples(Sample, (Operator4Sample shr (14 - 9)));
      end;
    7:
      begin
        Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
        Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, 0);
        Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, 0);
        Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, 0);
        Sample := Operator1Sample shr (14 - 9);
        Sample := FMChannelMixSamples(Sample, (Operator2Sample shr (14 - 9)));
        Sample := FMChannelMixSamples(Sample, (Operator3Sample shr (14 - 9)));
        Sample := FMChannelMixSamples(Sample, (Operator4Sample shr (14 - 9)));
      end;
  else
    begin
      Assert(0 <> 0);
      Operator1Sample := FMOperatorProcess(Channel.Operators[0], AmplitudeModulation, AmplitudeModulationShift, FeedbackModulation);
      Operator2Sample := FMOperatorProcess(Channel.Operators[1], AmplitudeModulation, AmplitudeModulationShift, Operator1Sample);
      Operator3Sample := FMOperatorProcess(Channel.Operators[2], AmplitudeModulation, AmplitudeModulationShift, Operator2Sample);
      Operator4Sample := FMOperatorProcess(Channel.Operators[3], AmplitudeModulation, AmplitudeModulationShift, Operator3Sample);
      Sample := Operator4Sample shr (14 - 9);
    end;
  end;
  Channel.Operator1PreviousSamples[1] := Channel.Operator1PreviousSamples[0];
  Channel.Operator1PreviousSamples[0] := Word(Operator1Sample);
  Result := Sample;
end;

end.
