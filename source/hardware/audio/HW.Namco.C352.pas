unit HW.Namco.C352;

interface

uses
  System.SysUtils, Core.Snapshots;

type
  TC352Frame = array[0..3] of SmallInt;

  TC352 = class
  private
    type
      TVoice = record
        Registers: array[0..7] of Word;
        Position: Cardinal;
        Counter: Word;
        CurrentSample, LastSample: SmallInt;
        Volume: array[0..3] of Byte;
      end;

      PVoice = ^TVoice;
  private
    FWave: TBytes;
    FVoices: array[0..31] of TVoice;
    FMuLaw: array[Byte] of SmallInt;
    FControl, FNoise: Word;
    procedure Fetch(var Voice: TVoice);
    procedure ApplyKeys;
  public
    constructor Create(const Wave: TBytes);
    procedure Reset;
    function Read(Index: Cardinal): Word;
    procedure Write(Index: Cardinal; Value: Word; Mask: Word = $FFFF);
    function Sample: TC352Frame;
    procedure SerializeState(State: TStateArchive);
  end;

implementation

const
  FrontVolume = 0;
  RearVolume = 1;
  Frequency = 2;
  Flags = 3;
  Bank = 4;
  Start = 5;
  Finish = 6;
  LoopAt = 7;
  Busy = $8000;
  KeyOn = $4000;
  KeyOff = $2000;
  LoopHistory = $0800;
  PhaseRearLeft = $0200;
  PhaseFrontLeft = $0100;
  PhaseRight = $0080;
  Backwards = $0040;
  Linked = $0020;
  Noise = $0010;
  MuLaw = $0008;
  Unfiltered = $0004;
  Looping = $0002;
  Reverse = $0001;
  PhaseMask: array[0..3] of Word = (PhaseFrontLeft, PhaseRight, PhaseRearLeft, PhaseRight);

constructor TC352.Create(const Wave: TBytes);
begin
  inherited Create;
  FWave := Wave;
  var Magnitude := 0;
  for var I := 0 to 127 do
  begin
    FMuLaw[I] := Magnitude shl 5;
    FMuLaw[I + 128] := -32 - FMuLaw[I];
    case I of
      0..15:
        Inc(Magnitude);
      16..23:
        Inc(Magnitude, 2);
      24..47:
        Inc(Magnitude, 4);
      48..99:
        Inc(Magnitude, 8);
    else
      Inc(Magnitude, 16);
    end;
  end;
  Reset;
end;

procedure TC352.Reset;
begin
  FillChar(FVoices, SizeOf(FVoices), 0);
  FControl := 0;
  FNoise := $1234;
end;

procedure TC352.Fetch(var Voice: TVoice);
begin
  var Mode := Voice.Registers[Flags];
  Voice.LastSample := Voice.CurrentSample;
  if Mode and Noise <> 0 then
  begin
    var Taps: Word := 0;
    if Odd(FNoise) then
      Taps := $FFF6;
    FNoise := (FNoise shr 1) xor Taps;
    Voice.CurrentSample := SmallInt(FNoise);
    Exit;
  end;
  var PCM: Byte := 0;
  if Voice.Position < Cardinal(Length(FWave)) then
    PCM := FWave[Voice.Position];
  if Mode and MuLaw <> 0 then
    Voice.CurrentSample := FMuLaw[PCM]
  else
    Voice.CurrentSample := Integer(ShortInt(PCM)) * 256;

  var Offset := Word(Voice.Position);
  if Mode and (Looping or Reverse) = (Looping or Reverse) then
  begin
    if (Mode and Backwards <> 0) and (Offset = Voice.Registers[LoopAt]) then
      Mode := Mode and not Word(Backwards)
    else if (Mode and Backwards = 0) and (Offset = Voice.Registers[Finish]) then
      Mode := Mode or Backwards;
    Voice.Position := (Voice.Position + $FFFFFF + 2 * Cardinal(Ord(Mode and Backwards = 0))) and $FFFFFF;
  end
  else if Offset = Voice.Registers[Finish] then
  begin
    if Mode and Looping <> 0 then
    begin
      var NextBank := Voice.Position and $FF0000;
      if Mode and Linked <> 0 then
        NextBank := Cardinal(Voice.Registers[Start] and $FF) shl 16;
      Voice.Position := NextBank or Voice.Registers[LoopAt];
      Mode := Mode or LoopHistory;
    end
    else
    begin
      Mode := (Mode or KeyOff) and not Word(Busy);
      Voice.CurrentSample := 0;
    end;
  end
  else
    Voice.Position := (Voice.Position + $FFFFFF + 2 * Cardinal(Ord(Mode and Reverse = 0))) and $FFFFFF;
  Voice.Registers[Flags] := Mode;
end;

procedure TC352.ApplyKeys;
begin
  for var I := 0 to High(FVoices) do
  begin
    var Voice: PVoice := @FVoices[I];
    var Mode := Voice.Registers[Flags];
    if Mode and KeyOn <> 0 then
    begin
      Voice.Position := (Cardinal(Voice.Registers[Bank] and $FF) shl 16) or Voice.Registers[Start];
      Voice.Counter := $FFFF;
      Voice.CurrentSample := 0;
      Voice.LastSample := 0;
      FillChar(Voice.Volume, SizeOf(Voice.Volume), 0);
      Mode := (Mode or Busy) and not Word(KeyOn or LoopHistory);
    end;
    if Mode and KeyOff <> 0 then
    begin
      Voice.Counter := $FFFF;
      Mode := Mode and not Word(KeyOff or Busy);
    end;
    Voice.Registers[Flags] := Mode;
  end;
end;

function TC352.Read(Index: Cardinal): Word;
begin
  case Index of
    0..$FF:
      Result := FVoices[Index shr 3].Registers[Index and 7];
    $200:
      Result := FControl;
  else
    Result := 0;
  end;
end;

procedure TC352.Write(Index: Cardinal; Value, Mask: Word);
begin
  case Index of
    0..$FF:
      FVoices[Index shr 3].Registers[Index and 7] := (Read(Index) and not Mask) or (Value and Mask);
    $200:
      FControl := (FControl and not Mask) or (Value and Mask);
    $202:
      if Mask = $FFFF then
        ApplyKeys;
  end;
end;

function TC352.Sample: TC352Frame;
var
  Mix: array[0..3] of Integer;
begin
  FillChar(Mix, SizeOf(Mix), 0);
  for var I := 0 to High(FVoices) do
  begin
    var Voice: PVoice := @FVoices[I];
    if Voice.Registers[Flags] and Busy = 0 then
      Continue;
    var Counter := Cardinal(Voice.Counter) + Voice.Registers[Frequency];
    if Counter > $FFFF then
      Fetch(Voice^);
    var Level := Integer(Voice.CurrentSample);
    if Voice.Registers[Flags] and Unfiltered = 0 then
      Level := Integer(Voice.LastSample) + (Int64(Word(Counter)) * (Level - Voice.LastSample)) div 65536;
    for var Channel := 0 to 3 do
    begin
      if (Counter xor Voice.Counter) and $18000 <> 0 then
      begin
        var Shift := (1 - (Channel and 1)) * 8;
        var Target := Byte(Voice.Registers[FrontVolume + Channel div 2] shr Shift);
        if Voice.Volume[Channel] < Target then
          Inc(Voice.Volume[Channel])
        else if Voice.Volume[Channel] > Target then
          Dec(Voice.Volume[Channel]);
      end;
      var SignedLevel := Level;
      if Voice.Registers[Flags] and PhaseMask[Channel] <> 0 then
        SignedLevel := -SignedLevel;
      Inc(Mix[Channel], (SignedLevel * Voice.Volume[Channel]) div 256);
    end;
    Voice.Counter := Word(Counter);
  end;
  for var Channel := 0 to 3 do
    Result[Channel] := SmallInt(Word(Mix[Channel] div 8));
end;

procedure TC352.SerializeState(State: TStateArchive);
begin
  State.Field(FVoices, SizeOf(FVoices));
  State.Field(FControl, SizeOf(FControl));
  State.Field(FNoise, SizeOf(FNoise));
end;

end.

