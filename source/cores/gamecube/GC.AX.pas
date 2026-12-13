unit GC.AX;

interface

uses
  GC.Memory.Types, System.SysUtils, Core.Snapshots;

type
  EGameCubeAX = class(Exception);

  TGameCubeAX = class
  private
    const
      FrameSamples = 160;
      BusBytes = FrameSamples * 4;
  private
    FRAM: TGameCubeRAM;
    FBeforeRAM: TGameCubeRAMAccess;
    FARAM: TBytes;
    FLegacy: Boolean;
    FCompressor: Word;
    FMix: array[0..8, 0..FrameSamples - 1] of Int64;
    function RAMAddress(Address, Count: Cardinal): Cardinal;
    function ReadWord(Address: Cardinal): Word;
    function ReadAddress(Address: Cardinal): Cardinal;
    procedure WriteWord(Address: Cardinal; Value: Word);
    procedure WriteAddress(Address, Value: Cardinal);
    procedure BeginFrame(Address: Cardinal);
    procedure MixVoices(Address: Cardinal);
    function MixVoice(Address: Cardinal): Cardinal;
    procedure StoreBuses(Address: Cardinal; Bus, Count: Integer);
    procedure AddBus(Address: Cardinal; Bus, Volume: Integer);
    procedure SetStereo(Address: Cardinal; Opposite: Boolean);
    procedure Compress(Threshold, ReleaseFrames: Word; Address: Cardinal);
    procedure Output(Surround, Stereo: Cardinal);
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(const RAM: TGameCubeRAM; const ARAM: TBytes; BeforeRAM: TGameCubeRAMAccess = nil);
    procedure Reset(Signature: Cardinal);
    procedure Execute(Address: Cardinal; Words: Word);
    class function Supports(Signature: Cardinal): Boolean; static;
  end;

implementation

uses
  System.Math;

const
  LegacyAX = $4E8A8B21;

class function TGameCubeAX.Supports(Signature: Cardinal): Boolean;
begin
  Result := (Signature = LegacyAX) or (Signature = $07F88145) or
    (Signature = $3AD3B7AC) or (Signature = $3DAF59B9) or (Signature = $E2136399);
end;

constructor TGameCubeAX.Create(const RAM: TGameCubeRAM; const ARAM: TBytes; BeforeRAM: TGameCubeRAMAccess);
begin
  inherited Create;
  FRAM := RAM;
  FBeforeRAM := BeforeRAM;
  FARAM := ARAM;
end;

procedure TGameCubeAX.Reset(Signature: Cardinal);
begin
  FLegacy := Signature = LegacyAX;
  FCompressor := 0;
  FillChar(FMix, SizeOf(FMix), 0);
end;

function TGameCubeAX.RAMAddress(Address, Count: Cardinal): Cardinal;
begin
  Result := Address and $3FFFFFFF;
  if UInt64(Result) + Count > UInt64(FRAM.Size) then
    raise EGameCubeAX.CreateFmt('Invalid GameCube AX RAM range %.8x + %d', [Address, Count]);
  if Assigned(FBeforeRAM) and (Count <> 0) then
    FBeforeRAM(Result, Count);
end;

function TGameCubeAX.ReadWord(Address: Cardinal): Word;
begin
  Result := Word(FRAM.Data[Address]) shl 8 or FRAM.Data[Address + 1];
end;

function TGameCubeAX.ReadAddress(Address: Cardinal): Cardinal;
begin
  Result := Cardinal(ReadWord(Address)) shl 16 or ReadWord(Address + 2);
end;

procedure TGameCubeAX.WriteWord(Address: Cardinal; Value: Word);
begin
  FRAM.Data[Address] := Byte(Value shr 8);
  FRAM.Data[Address + 1] := Byte(Value);
end;

procedure TGameCubeAX.WriteAddress(Address, Value: Cardinal);
begin
  WriteWord(Address, Word(Value shr 16));
  WriteWord(Address + 2, Word(Value));
end;

procedure TGameCubeAX.BeginFrame(Address: Cardinal);
begin
  Address := RAMAddress(Address, 9 * 6);
  for var Bus := 0 to 8 do
  begin
    var Initial := Integer(ReadAddress(Address));
    var Delta := SmallInt(ReadWord(Address + 4));
    if Initial = 0 then
      Delta := 0;
    for var Sample := 0 to FrameSamples - 1 do
      FMix[Bus, Sample] := Int64(Initial) + Sample * Delta;
    Inc(Address, 6);
  end;
end;

procedure TGameCubeAX.MixVoices(Address: Cardinal);
begin
  for var Voice := 1 to 256 do
  begin
    if Address = 0 then
      Exit;
    Address := MixVoice(Address);
  end;
  if Address <> 0 then
    raise EGameCubeAX.Create('GameCube AX voice list does not terminate');
end;

function TGameCubeAX.MixVoice(Address: Cardinal): Cardinal;
const
  MixerSlot: array[0..8] of Byte = (9, 11, 23, 13, 15, 25, 17, 19, 21);
  LastSlot: array[0..8] of Byte = (41, 44, 47, 42, 45, 48, 43, 46, 49);
  EnableBit: array[0..8] of Word = (1, 2, 4, 16, 32, 128, 512, 1024, 4096);
  RampBit: array[0..8] of Word = (8, 8, 8, 64, 64, 256, 2048, 2048, 8192);
  StateWord = 7;
  FormatWord = 56;
  LoopAddressWord = 57;
  EndAddressWord = 59;
  CurrentAddressWord = 61;
  PredictorWord = 80;
  FractionWord = 85;
var
  PB: array[0..97] of Word;
  Last: array[0..8] of SmallInt;
  Cursor: Cardinal;
  Predictor, Recent, Older: Integer;

  function Pair(Index: Integer): Cardinal;
  begin
    Result := Cardinal(PB[Index]) shl 16 or PB[Index + 1];
  end;

  procedure SetPair(Index: Integer; Value: Cardinal);
  begin
    PB[Index] := Word(Value shr 16);
    PB[Index + 1] := Word(Value);
  end;

  function ARAMByte(Index: Cardinal): Byte;
  begin
    Result := 0;
    if Index < Cardinal(Length(FARAM)) then
      Result := FARAM[Index];
  end;

  function Decode: Integer;
  begin
    if PB[StateWord] <> 1 then
      Exit(0);
    if Cursor > Pair(EndAddressWord) then
    begin
      Cursor := Pair(LoopAddressWord);
      if PB[55] = 0 then
      begin
        PB[StateWord] := 0;
        Exit(0);
      end;
      Predictor := PB[90];
      if PB[8] = 1 then
      begin
        Recent := SmallInt(PB[91]);
        Older := SmallInt(PB[92]);
      end;
      if not FLegacy then
        PB[97] := Word(PB[97] + 1)
      else
        PB[93] := Word(PB[93] + 1);
    end;

    case PB[FormatWord] of
      $00:
        begin
          if Cursor and 15 = 0 then
          begin
            Predictor := ARAMByte(Cursor shr 1);
            Inc(Cursor, 2);
          end;
          var Nibble := Integer(ARAMByte(Cursor shr 1) shr ((1 - Cursor and 1) * 4) and $F);
          if Nibble >= 8 then
            Dec(Nibble, 16);
          var Coef := (Predictor shr 4 and 7) * 2 + 63;
          var Value := (Nibble shl (Predictor and 15)) * Int64(2048) + 1024 +
            SmallInt(PB[Coef]) * Int64(Recent) + SmallInt(PB[Coef + 1]) * Int64(Older);
          Result := EnsureRange(Value div 2048 - Ord((Value < 0) and (Value mod 2048 <> 0)), -32768, 32767);
        end;
      $0A:
        Result := SmallInt(Word(Word(ARAMByte(Cursor shl 1)) shl 8 or ARAMByte(Cursor shl 1 or 1)));
      $19:
        Result := ShortInt(ARAMByte(Cursor)) * 256;
    else
      raise EGameCubeAX.CreateFmt('Unsupported GameCube AX sample format %.4x', [PB[FormatWord]]);
    end;
    Inc(Cursor);
    Older := Recent;
    Recent := Result;
  end;

begin
  var WordCount := Length(PB);
  if FLegacy then
    Dec(WordCount, 4);
  Address := RAMAddress(Address, WordCount * 2);
  for var Param := 0 to WordCount - 1 do
    PB[Param] := ReadWord(Address + Cardinal(Param * 2));
  Result := Pair(0);
  var Updates := Pair(39);
  if (PB[StateWord] <> 1) and (Updates = 0) then
    Exit;
  Cursor := Pair(CurrentAddressWord);
  Predictor := PB[PredictorWord];
  Recent := SmallInt(PB[81]);
  Older := SmallInt(PB[82]);
  var Fraction := Integer(PB[FractionWord]);
  var Left := Integer(SmallInt(PB[88]));
  var Right := Integer(SmallInt(PB[89]));
  FillChar(Last, SizeOf(Last), 0);
  for var Sample := 0 to FrameSamples - 1 do
  begin
    if (Sample mod 32 = 0) and (Updates <> 0) then
    begin
      var Count := PB[34 + Sample div 32];
      var Data := RAMAddress(Updates, Cardinal(Count) * 4);
      for var UpdateIndex := 1 to Count do
      begin
        var Slot := ReadWord(Data);
        if (Slot >= 4) and (Slot < WordCount) then
        begin
          PB[Slot] := ReadWord(Data + 2);
          case Slot of
            61, 62:
              Cursor := Pair(CurrentAddressWord);
            80:
              Predictor := PB[PredictorWord];
            81:
              Recent := SmallInt(PB[81]);
            82:
              Older := SmallInt(PB[82]);
            85:
              Fraction := PB[FractionWord];
            88:
              Left := SmallInt(PB[88]);
            89:
              Right := SmallInt(PB[89]);
          end;
        end;
        Inc(Data, 4);
      end;
      Inc(Updates, Cardinal(Count) * 4);
    end;
    if PB[StateWord] <> 1 then
      Continue;
    var Mixer := PB[6];
    var VoiceSample: Integer;
    if PB[4] = 2 then
      VoiceSample := Decode
    else
    begin
      Inc(Fraction, Min(Pair(83), Cardinal(4 shl 16)));
      while Fraction >= $10000 do
      begin
        Left := Right;
        Right := Decode;
        Dec(Fraction, $10000);
      end;
      VoiceSample := Left + (Right - Left) * Int64(Fraction) div $10000;
    end;
    if not FLegacy and (PB[93] <> 0) then
    begin
      VoiceSample := EnsureRange((Int64(PB[95]) * VoiceSample +
        Int64(SmallInt(PB[96])) * SmallInt(PB[94])) div $8000, -32768, 32767);
      PB[94] := Word(VoiceSample);
    end;
    VoiceSample := VoiceSample * Integer(SmallInt(PB[50])) div $8000;
    PB[50] := Word(PB[50] + SmallInt(PB[51]));
    for var Bus := 0 to 8 do
    begin
      var Enabled := Mixer and EnableBit[Bus] <> 0;
      var Ramp := Mixer and RampBit[Bus] <> 0;
      if FLegacy then
      begin
        case Bus of
          0, 1:
            Enabled := True;
          2:
            Enabled := Mixer and $14 = $04;
          3, 4:
            Enabled := Mixer and $01 <> 0;
          5:
            Enabled := Mixer and $05 = $05;
          6, 7:
            Enabled := (Mixer and $02 <> 0) or (Mixer and $16 = $10);
          8:
            Enabled := Mixer and $06 = $06;
        end;
        Ramp := Mixer and $08 <> 0;
      end;
      if not Enabled then
        Continue;
      var Slot := MixerSlot[Bus];
      var Mixed := VoiceSample * Int64(PB[Slot]) div $8000;
      Inc(FMix[Bus, Sample], Mixed);
      Last[Bus] := SmallInt(EnsureRange(Mixed, -32768, 32767));
      if Ramp then
        PB[Slot] := Word(PB[Slot] + SmallInt(PB[Slot + 1]));
    end;
  end;
  SetPair(CurrentAddressWord, Cursor);
  PB[PredictorWord] := Word(Predictor);
  PB[81] := Word(Recent);
  PB[82] := Word(Older);
  PB[FractionWord] := Word(Fraction);
  PB[88] := Word(Left);
  PB[89] := Word(Right);
  for var Bus := 0 to 8 do
    PB[LastSlot[Bus]] := Word(Last[Bus]);
  for var Param := 4 to WordCount - 1 do
    WriteWord(Address + Cardinal(Param * 2), PB[Param]);
end;

procedure TGameCubeAX.StoreBuses(Address: Cardinal; Bus, Count: Integer);
begin
  Address := RAMAddress(Address, Count * BusBytes);
  for var Channel := Bus to Bus + Count - 1 do
    for var Sample := 0 to FrameSamples - 1 do
    begin
      WriteAddress(Address, Cardinal(FMix[Channel, Sample]));
      Inc(Address, 4);
    end;
end;

procedure TGameCubeAX.AddBus(Address: Cardinal; Bus, Volume: Integer);
begin
  Address := RAMAddress(Address, BusBytes);
  for var Sample := 0 to FrameSamples - 1 do
  begin
    Inc(FMix[Bus, Sample], Int64(Integer(ReadAddress(Address))) * Volume div $8000);
    Inc(Address, 4);
  end;
end;

procedure TGameCubeAX.SetStereo(Address: Cardinal; Opposite: Boolean);
begin
  Address := RAMAddress(Address, BusBytes);
  for var Sample := 0 to FrameSamples - 1 do
  begin
    var Source := Int64(Integer(ReadAddress(Address)));
    FMix[0, Sample] := Source;
    FMix[1, Sample] := Source;
    FMix[2, Sample] := 0;
    if Opposite then
      FMix[0, Sample] := -Source;
    Inc(Address, 4);
  end;
end;

procedure TGameCubeAX.Compress(Threshold, ReleaseFrames: Word; Address: Cardinal);
begin
  var Triggered := False;
  for var Sample := 0 to FrameSamples - 1 do
    if (Abs(FMix[0, Sample]) > Threshold) or (Abs(FMix[1, Sample]) > Threshold) then
    begin
      Triggered := True;
      Break;
    end;
  var Curve: Cardinal;
  if Triggered then
  begin
    Curve := FCompressor;
    FCompressor := ReleaseFrames;
  end
  else if FCompressor > 0 then
  begin
    Dec(FCompressor);
    Curve := FCompressor + 11;
  end
  else
    Exit;
  Address := RAMAddress(Address + Curve * FrameSamples * 2, FrameSamples * 2);
  for var Sample := 0 to FrameSamples - 1 do
  begin
    var Gain := ReadWord(Address + Cardinal(Sample * 2));
    FMix[0, Sample] := FMix[0, Sample] * Gain div $8000;
    FMix[1, Sample] := FMix[1, Sample] * Gain div $8000;
  end;
end;

procedure TGameCubeAX.Output(Surround, Stereo: Cardinal);
begin
  StoreBuses(Surround, 2, 1);
  Stereo := RAMAddress(Stereo, BusBytes);
  for var Sample := 0 to FrameSamples - 1 do
  begin
    WriteWord(Stereo, Word(EnsureRange(FMix[1, Sample], -32768, 32767)));
    WriteWord(Stereo + 2, Word(EnsureRange(FMix[0, Sample], -32768, 32767)));
    Inc(Stereo, 4);
  end;
end;

procedure TGameCubeAX.Execute(Address: Cardinal; Words: Word);
var
  Cursor, Limit: Cardinal;

  function NextWord: Word;
  begin
    if Cursor >= Limit then
      raise EGameCubeAX.Create('Truncated GameCube AX command list');
    Result := ReadWord(Cursor);
    Inc(Cursor, 2);
  end;

  function NextAddress: Cardinal;
  begin
    Result := Cardinal(NextWord) shl 16;
    Result := Result or NextWord;
  end;

  procedure BeginList(ListAddress: Cardinal; ListWords: Word);
  begin
    if (ListWords = 0) or (ListWords > 512) then
      raise EGameCubeAX.CreateFmt('Invalid GameCube AX command list length %d', [ListWords]);
    Cursor := RAMAddress(ListAddress, ListWords * 2);
    Limit := Cursor + ListWords * 2;
  end;

begin
  BeginList(Address, Words);
  var Voices: Cardinal := 0;
  for var CommandIndex := 1 to 2048 do
  begin
    var Command := NextWord;
    case Command of
      $00:
        BeginFrame(NextAddress);
      $01:
        begin
          var Source := NextAddress;
          for var Group := 0 to 2 do
          begin
            var Volume := NextWord;
            for var Channel := 0 to 2 do
              AddBus(Source + Cardinal(Channel * BusBytes), Group * 3 + Channel, Volume);
          end;
        end;
      $02:
        Voices := NextAddress;
      $03:
        MixVoices(Voices);
      $04, $05, $09:
        begin
          if Command <> $09 then
          begin
            var Dest := NextAddress;
            if Dest <> 0 then
              StoreBuses(Dest, (Command - 3) * 3, 3);
          end;
          var Source := NextAddress;
          for var Bus := 0 to 2 do
            AddBus(Source + Cardinal(Bus * BusBytes), Bus, $8000);
        end;
      $06:
        StoreBuses(NextAddress, 0, 3);
      $07, $11:
        SetStereo(NextAddress, Command = $11);
      $0A..$0C:
        ;
      $0D:
        begin
          var Source := NextAddress;
          BeginList(Source, NextWord);
        end;
      $0E:
        begin
          var Surround := NextAddress;
          Output(Surround, NextAddress);
        end;
      $0F:
        Exit;
      $10:
        begin
          StoreBuses(NextAddress, 6, 2);
          var Source := RAMAddress(NextAddress, 2 * BusBytes);
          for var Sample := 0 to FrameSamples - 1 do
          begin
            FMix[6, Sample] := Integer(ReadAddress(Source + Cardinal(Sample * 4)));
            FMix[7, Sample] := Integer(ReadAddress(Source + BusBytes + Cardinal(Sample * 4)));
            Inc(FMix[0, Sample], FMix[6, Sample]);
            Dec(FMix[1, Sample], FMix[7, Sample]);
          end;
        end;
      $12:
        begin
          var Threshold := NextWord;
          var ReleaseFrames := NextWord;
          Compress(Threshold, ReleaseFrames, NextAddress);
        end;
      $13:
        begin
          StoreBuses(NextAddress, 3, 3);
          StoreBuses(NextAddress, 8, 1);
          AddBus(NextAddress, 0, $8000);
          AddBus(NextAddress, 1, $8000);
          AddBus(NextAddress, 6, $8000);
          AddBus(NextAddress, 7, $8000);
        end;
    else
      raise EGameCubeAX.CreateFmt('Unsupported GameCube AX command %.4x', [Command]);
    end;
  end;
  raise EGameCubeAX.Create('GameCube AX command list does not terminate');
end;

procedure TGameCubeAX.SerializeState(State: TStateArchive);
begin
  State.Field(FLegacy, SizeOf(FLegacy));
  State.Field(FCompressor, SizeOf(FCompressor));
  State.Field(FMix, SizeOf(FMix));
end;

end.

