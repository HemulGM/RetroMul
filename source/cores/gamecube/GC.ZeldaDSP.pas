unit GC.ZeldaDSP;

interface

uses
  GC.Memory.Types, System.SysUtils, System.Generics.Collections, Core.Snapshots;

type
  EGameCubeZeldaDSP = class(Exception);

  TGameCubeZeldaMail = procedure(Mail: Cardinal; Clock: UInt64; IRQ: Boolean) of object;

  TGameCubeZeldaDSP = class
  private
    const
      FrameSamples = 80;
      VoiceBytes = $180;
      VoiceLimit = 4096;
  private
    type
      TBus = (FrontLeft, FrontRight, BackLeft, BackRight, FrontLeftWet, FrontRightWet,
        BackLeftWet, BackRightWet, Aux0Wet, Aux1Wet, Aux0, Aux1, Aux2);

      TVoice = array[0..$BF] of Word;

      TFrame = array[0..FrameSamples - 1] of SmallInt;

      TCommand = record
        Count: Integer;
        Data: array[0..7] of Cardinal;
      end;
  private
    FRAM: TGameCubeRAM;
    FBeforeRAM: TGameCubeRAMAccess;
    FARAM: TBytes;
    FMail: TGameCubeZeldaMail;
    FCommands: TQueue<TCommand>;
    FPacket: TCommand;
    FPacketSize, FSyncWords, FVoiceIndex, FVoiceCount: Integer;
    FFrameIndex, FFrameCount: Integer;
    FLight, FFrameSync, FCombinedFilter, FLoudSurround, FWaitingAck: Boolean;
    FVoiceBase, FLeftOut, FRightOut: Cardinal;
    FOutputGain: Word;
    FResample, FWaveTable: array[0..255] of SmallInt;
    FSine: array[0..127] of SmallInt;
    FAFC: array[0..31] of SmallInt;
    FBuses: array[TBus, 0..FrameSamples - 1] of Integer;
    function RAMAddress(Address, Count: Cardinal): Cardinal;
    function ReadWord(Address: Cardinal): Word; inline;
    procedure WriteWord(Address: Cardinal; Value: Word); inline;
    function AuxByte(Address: UInt64): Byte; inline;
    procedure AcceptWord(Mail: Cardinal; Clock: UInt64);
    procedure ExecuteCommands(Clock: UInt64);
    procedure Confirm(Token: Word; Clock: UInt64);
    procedure RenderGroup(Index: Integer; Bits: Word; Clock: UInt64);
    procedure EndFrame(Clock: UInt64);
    procedure RenderVoice(Index: Integer);
    procedure FetchSamples(var Voice: TVoice; out Frame: TFrame);
    procedure FilterVoice(var Voice: TVoice; var Frame: TFrame);
    procedure Mix(Bus: TBus; const Frame: TFrame; StartVolume, EndVolume: Integer);
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(const RAM: TGameCubeRAM; const ARAM: TBytes; Mail: TGameCubeZeldaMail; BeforeRAM: TGameCubeRAMAccess = nil);
    destructor Destroy; override;
    class function Supports(Signature: Cardinal): Boolean; static;
    procedure Start(Signature: Cardinal; Clock: UInt64);
    function Receive(Mail: Cardinal; Clock: UInt64): Boolean;
  end;

implementation

uses
  System.Classes, System.Math;

const
  MailInit = $DCD10000;
  MailSync = $DCD10004;
  MailFrameEnd = $DCD10005;
  MailToken = $F3550000;
  BusAddress: array[TGameCubeZeldaDSP.TBus] of Word =
    ($D00, $D60, $F40, $CA0, $E80, $EE0, $C00, $C50, $DC0, $E20, $9A0, $FA0, $B00);

function ClampPCM(Value: Int64): SmallInt; inline;
begin
  Result := SmallInt(EnsureRange(Value, -32768, 32767));
end;

function FixedShift(Value: Int64; Bits: Integer): Integer; inline;
begin
  if Value >= 0 then
    Result := Value shr Bits
  else
    Result := not (not Value shr Bits);
end;

class function TGameCubeZeldaDSP.Supports(Signature: Cardinal): Boolean;
begin
  case Signature of
    $42F64AC4, $267FD05A, $56D36052, $86840740, $2FCDF1EC, $6CA33A6D:
      Result := True;
  else
    Result := False;
  end;
end;

constructor TGameCubeZeldaDSP.Create(const RAM: TGameCubeRAM; const ARAM: TBytes; Mail: TGameCubeZeldaMail; BeforeRAM: TGameCubeRAMAccess);
begin
  inherited Create;
  FRAM := RAM;
  FBeforeRAM := BeforeRAM;
  FARAM := ARAM;
  FMail := Mail;
  FCommands := TQueue<TCommand>.Create;
end;

destructor TGameCubeZeldaDSP.Destroy;
begin
  FCommands.Free;
  inherited;
end;

procedure TGameCubeZeldaDSP.Start(Signature: Cardinal; Clock: UInt64);
begin
  FLight := Signature = $42F64AC4;
  FFrameSync := (Signature = $267FD05A) or (Signature = $56D36052);
  FCombinedFilter := Signature = $6CA33A6D;
  FLoudSurround := (Signature = $2FCDF1EC) or FCombinedFilter;
  FCommands.Clear;
  FPacketSize := 0;
  FSyncWords := 0;
  FVoiceCount := 0;
  FVoiceIndex := 0;
  FFrameCount := 0;
  FFrameIndex := 0;
  FWaitingAck := False;
  FVoiceBase := 0;
  FillChar(FBuses, SizeOf(FBuses), 0);
  if FLight then
    FMail($88881111, Clock, False)
  else
  begin
    FMail(MailInit, Clock, True);
    FMail(MailToken or $1111, Clock, False);
  end;
end;

function TGameCubeZeldaDSP.RAMAddress(Address, Count: Cardinal): Cardinal;
begin
  Result := Address and $3FFFFFFF;
  if UInt64(Result) + Count > UInt64(FRAM.Size) then
    raise EGameCubeZeldaDSP.CreateFmt('Invalid GameCube JAudio RAM range %.8x + %d', [Address, Count]);
  if Assigned(FBeforeRAM) and (Count <> 0) then
    FBeforeRAM(Result, Count);
end;

function TGameCubeZeldaDSP.ReadWord(Address: Cardinal): Word;
begin
  Result := Word(FRAM.Data[Address]) shl 8 or FRAM.Data[Address + 1];
end;

procedure TGameCubeZeldaDSP.WriteWord(Address: Cardinal; Value: Word);
begin
  FRAM.Data[Address] := Byte(Value shr 8);
  FRAM.Data[Address + 1] := Byte(Value);
end;

function TGameCubeZeldaDSP.AuxByte(Address: UInt64): Byte;
begin
  Result := 0;
  if Address < UInt64(Length(FARAM)) then
    Result := FARAM[NativeInt(Address)];
end;

function TGameCubeZeldaDSP.Receive(Mail: Cardinal; Clock: UInt64): Boolean;
begin
  Result := True;
  if FPacketSize <> 0 then
    AcceptWord(Mail, Clock)
  else if FSyncWords <> 0 then
  begin
    if FFrameSync then
    begin
      var Group := (2 - FSyncWords) * 2;
      if Group * 16 < FVoiceCount then
        RenderGroup(Group, Word(Mail shr 16), Clock);
      if (Group + 1) * 16 < FVoiceCount then
        RenderGroup(Group + 1, Word(Mail), Clock);
      Dec(FSyncWords);
      if FSyncWords = 0 then
        EndFrame(Clock);
    end
    else
    begin
      FSyncWords := 0;
      RenderGroup((Mail shr 16) and $FF, Word(Mail), Clock);
    end;
  end
  else if FLight then
  begin
    if (Mail = 0) and (FFrameIndex < FFrameCount) then
    begin
      for var Voice := 0 to FVoiceCount - 1 do
        RenderVoice(Voice);
      EndFrame(Clock);
      FMail(0, Clock, True);
      Exit;
    end;
    case (Mail shr 24) and $7F of
      $00:
        FPacketSize := 1;
      $01:
        FPacketSize := 5;
      $02, $0C:
        FPacketSize := 3;
      $03:
        Exit;
    else
      raise EGameCubeZeldaDSP.CreateFmt('Invalid GameCube JAudio light command %.8x', [Mail]);
    end;
    FPacket.Count := 0;
    AcceptWord(Mail, Clock);
  end
  else if Mail and $80000000 <> 0 then
    case Word(Mail) of
      $0002:
        Result := False;
      $0003:
        begin
          FWaitingAck := False;
          ExecuteCommands(Clock);
        end;
    else
      raise EGameCubeZeldaDSP.CreateFmt('Unsupported GameCube JAudio task mail %.8x', [Mail]);
    end
  else if Word(Mail) = 0 then
  begin
    if FFrameIndex >= FFrameCount then
      raise EGameCubeZeldaDSP.Create('GameCube JAudio synchronization without pending audio');
    FSyncWords := 1 + Ord(FFrameSync);
  end
  else
  begin
    FPacketSize := Word(Mail);
    if FPacketSize > Length(FPacket.Data) then
      raise EGameCubeZeldaDSP.CreateFmt('Invalid GameCube JAudio packet length %d', [FPacketSize]);
    FPacket.Count := 0;
  end;
end;

procedure TGameCubeZeldaDSP.AcceptWord(Mail: Cardinal; Clock: UInt64);
begin
  FPacket.Data[FPacket.Count] := Mail;
  Inc(FPacket.Count);
  if FPacket.Count = FPacketSize then
  begin
    FPacketSize := 0;
    if FCommands.Count >= 64 then
      raise EGameCubeZeldaDSP.Create('GameCube JAudio command queue is full');
    FCommands.Enqueue(FPacket);
    ExecuteCommands(Clock);
  end;
end;

procedure TGameCubeZeldaDSP.Confirm(Token: Word; Clock: UInt64);
begin
  if FLight then
    FMail($80000062 + ((Token shr 8) and $7F) * 2, Clock, False)
  else
  begin
    FMail(MailSync, Clock, True);
    FMail(MailToken or Token, Clock, False);
  end;
end;

procedure TGameCubeZeldaDSP.ExecuteCommands(Clock: UInt64);
begin
  while (FCommands.Count <> 0) and not FWaitingAck and (FFrameIndex = FFrameCount) do
  begin
    var Cmd := FCommands.Dequeue;
    var Header := Cmd.Data[0];
    var Opcode := (Header shr 24) and $7F;
    var Token := Word(Header shr 16);
    if Header and $80000000 = 0 then
      raise EGameCubeZeldaDSP.CreateFmt('Invalid GameCube JAudio command header %.8x', [Header]);
    case Opcode of
      $01:
        begin
          if (Cmd.Count <> 5) or (Word(Header) > VoiceLimit) or (FFrameSync and (Word(Header) > 64)) then
            raise EGameCubeZeldaDSP.Create('Invalid GameCube JAudio voice table command');
          FVoiceCount := Word(Header);
          FVoiceBase := RAMAddress(Cmd.Data[1], Cardinal(FVoiceCount * VoiceBytes));
          var Tables := RAMAddress(Cmd.Data[2], $400 + $100 * Ord(not FLight));
          for var I := 0 to High(FResample) do
          begin
            FResample[I] := SmallInt(ReadWord(Tables + Cardinal(I * 2)));
            FWaveTable[I] := SmallInt(ReadWord(Tables + $200 + Cardinal(I * 2)));
          end;
          if not FLight then
            for var I := 0 to High(FSine) do
              FSine[I] := SmallInt(ReadWord(Tables + $400 + Cardinal(I * 2)));
          Tables := RAMAddress(Cmd.Data[3], 64);
          for var I := 0 to High(FAFC) do
            FAFC[I] := SmallInt(ReadWord(Tables + Cardinal(I * 2)));
        end;
      $02:
        begin
          if Cmd.Count <> 3 + 2 * Ord(FCombinedFilter) then
            raise EGameCubeZeldaDSP.Create('Invalid GameCube JAudio render command');
          FFrameIndex := 0;
          FFrameCount := Byte(Token);
          FVoiceIndex := 0;
          FOutputGain := Word(Header);
          FLeftOut := RAMAddress(Cmd.Data[1], Cardinal(FFrameCount * FrameSamples * 2));
          FRightOut := RAMAddress(Cmd.Data[2], Cardinal(FFrameCount * FrameSamples * 2));
          if FLight then
            Confirm(Byte(Token), Clock);
          if (FVoiceCount = 0) and not FLight then
            while FFrameIndex < FFrameCount do
              EndFrame(Clock);
          Continue;
        end;
      $00, $03, $0A, $0B, $0C, $0D, $0F:
        ;
    else
      raise EGameCubeZeldaDSP.CreateFmt('Unsupported GameCube JAudio command %.2x', [Opcode]);
    end;
    Confirm(Token, Clock);
  end;
end;

procedure TGameCubeZeldaDSP.RenderGroup(Index: Integer; Bits: Word; Clock: UInt64);
begin
  if FFrameIndex >= FFrameCount then
    Exit;
  if (Index * 16 <> FVoiceIndex) and (FVoiceIndex <> 0) then
    raise EGameCubeZeldaDSP.CreateFmt('Unexpected GameCube JAudio voice group %d at voice %d', [Index, FVoiceIndex]);
  FVoiceIndex := Index * 16;
  for var Bit := 15 downto 0 do
  begin
    if FVoiceIndex >= FVoiceCount then
      Break;
    if (Bits and (1 shl Bit)) <> 0 then
      RenderVoice(FVoiceIndex);
    Inc(FVoiceIndex);
  end;
  if (FVoiceIndex >= FVoiceCount) and (FSyncWords = 0) then
    EndFrame(Clock);
end;

procedure TGameCubeZeldaDSP.EndFrame(Clock: UInt64);
begin
  // Output buffers and voice tables can outlive the mail that set them up.
  // A GPU copy may have been queued since then.
  if Assigned(FBeforeRAM) then
  begin
    FBeforeRAM(FLeftOut, FrameSamples * 2);
    FBeforeRAM(FRightOut, FrameSamples * 2);
  end;
  for var I := 0 to FrameSamples - 1 do
  begin
    WriteWord(FLeftOut + Cardinal(I * 2), Word(ClampPCM((Int64(FBuses[FrontLeft, I]) * FOutputGain) div 4096)));
    WriteWord(FRightOut + Cardinal(I * 2), Word(ClampPCM((Int64(FBuses[FrontRight, I]) * FOutputGain) div 4096)));
  end;
  Inc(FLeftOut, FrameSamples * 2);
  Inc(FRightOut, FrameSamples * 2);
  FillChar(FBuses, SizeOf(FBuses), 0);
  FVoiceIndex := 0;
  if not FLight then
    Confirm($FF00 or Word(FFrameIndex), Clock);
  Inc(FFrameIndex);
  if (FFrameIndex = FFrameCount) and not FLight then
  begin
    FWaitingAck := True;
    FMail(MailFrameEnd, Clock, True);
  end;
end;

procedure TGameCubeZeldaDSP.Mix(Bus: TBus; const Frame: TFrame; StartVolume, EndVolume: Integer);
begin
  if (StartVolume = 0) and (EndVolume = 0) then
    Exit;
  var Level := Int64(StartVolume) * 65536;
  var Delta := Int64(EndVolume - StartVolume) * 65536 div FrameSamples;
  for var Sample := 0 to High(Frame) do
  begin
    Inc(FBuses[Bus, Sample], FixedShift(Int64(Frame[Sample]) * FixedShift(Level, 16), 16));
    Inc(Level, Delta);
  end;
end;

procedure TGameCubeZeldaDSP.RenderVoice(Index: Integer);
var
  Voice: TVoice;
  Frame: TFrame;
begin
  var Address := FVoiceBase + Cardinal(Index * VoiceBytes);
  if Assigned(FBeforeRAM) then
    FBeforeRAM(Address, VoiceBytes);
  if (ReadWord(Address) = 0) or (ReadWord(Address + 2) <> 0) then
    Exit;
  for var I := 0 to High(Voice) do
    Voice[I] := ReadWord(Address + Cardinal(I * 2));
  FetchSamples(Voice, Frame);
  FilterVoice(Voice, Frame);
  var Fading := Voice[$85] <> 0;
  if (Voice[$2C] <> 0) and not FLight then
  begin
    var X := (Voice[$28] shr 8) and $7F;
    var Y := Voice[$28] and $7F;
    var Start := SmallInt(Voice[$2A]);
    var Target := SmallInt(Voice[$2B]);
    if Fading then
    begin
      Target := Start div 2;
      Voice[$2B] := Word(Target);
      if Target = 0 then
        Voice[1] := 1;
    end;
    for var Channel := 0 to 3 do
    begin
      var Pan := FixedShift(FSine[X xor ($7F * (1 - (Channel and 1)))] *
        FSine[Y xor ($7F * (1 - (Channel shr 1)))], 16 - Ord(FLoudSurround));
      var DryStart := FixedShift(Pan * Start, 16 - Ord(FLoudSurround));
      var DryEnd := FixedShift(Pan * Target, 16 - Ord(FLoudSurround));
      var Wet := SmallInt(Voice[$29]);
      Mix(TBus(Channel), Frame, DryStart, DryEnd);
      Mix(TBus(Channel + Ord(FrontLeftWet)), Frame, FixedShift(DryStart * Wet, 15),
        FixedShift(DryEnd * Wet, 15));
    end;
    Voice[$2A] := Word(Target);
  end
  else
  begin
    var AllSilent := True;
    for var Channel := 0 to 5 do
    begin
      var Slot := $08 + Channel * 4;
      var Start := SmallInt(Voice[Slot + 2]);
      var Target := SmallInt(Voice[Slot + 1]);
      if Fading then
      begin
        Target := Start div 2;
        Voice[Slot + 1] := Word(Target);
      end;
      if Target <> 0 then
        AllSilent := False;
      if Voice[Slot] = 0 then
        Continue;
      for var Bus := Low(TBus) to High(TBus) do
        if Voice[Slot] = BusAddress[Bus] then
        begin
          Mix(Bus, Frame, Start, Target);
          Voice[Slot + 2] := Word(Target);
          Break;
        end;
    end;
    if Fading and AllSilent then
      Voice[1] := 1;
  end;
  if Voice[6] = 0 then
    Voice[4] := 0;
  for var I := 0 to $7F do
    WriteWord(Address + Cardinal(I * 2), Voice[I]);
end;

procedure TGameCubeZeldaDSP.FilterVoice(var Voice: TVoice; var Frame: TFrame);
begin
  if Voice[$A8] <> 0 then
  begin
    var PreviousOut := Integer(SmallInt(Voice[$68]));
    var PreviousIn := Integer(SmallInt(Voice[$69]));
    if Voice[4] <> 0 then
    begin
      PreviousOut := 0;
      PreviousIn := 0;
    end;
    for var I := 0 to High(Frame) do
    begin
      var Input := Frame[I];
      PreviousOut := ClampPCM(PreviousOut + FixedShift((Input - PreviousIn) * Int64(Voice[$A8]), 7));
      PreviousIn := Input;
      Frame[I] := SmallInt(PreviousOut);
    end;
    Voice[$68] := Word(PreviousOut);
    Voice[$69] := Word(PreviousIn);
  end;
  if (Voice[$84] and $20 <> 0) and
    ((Voice[$A4] <> $7FFF) or ((Voice[$A5] or Voice[$A6] or Voice[$A7]) <> 0)) then
  begin
    var X1 := SmallInt(Voice[$54]);
    var X2 := SmallInt(Voice[$55]);
    var Y1 := SmallInt(Voice[$56]);
    var Y2 := SmallInt(Voice[$57]);
    for var I := 0 to High(Frame) do
    begin
      var Y := ClampPCM(FixedShift(Int64(SmallInt(Voice[$A4])) * X1 +
          SmallInt(Voice[$A5]) * Int64(X2) + SmallInt(Voice[$A6]) * Int64(Y1) +
          SmallInt(Voice[$A7]) * Int64(Y2), 15));
      X2 := X1;
      X1 := Frame[I];
      Y2 := Y1;
      Y1 := Y;
      Frame[I] := Y;
    end;
    Voice[$54] := Word(X1);
    Voice[$55] := Word(X2);
    Voice[$56] := Word(Y1);
    Voice[$57] := Word(Y2);
  end;
end;

procedure TGameCubeZeldaDSP.FetchSamples(var Voice: TVoice; out Frame: TFrame);
var
  Raw: array[0..1283] of SmallInt;
  Format: Word;
  Position, Ratio: Cardinal;
  Address: UInt64;
  Remaining: Cardinal;

  function Pair(Slot: Integer): Cardinal;
  begin
    Result := Cardinal(Voice[Slot]) shl 16 or Voice[Slot + 1];
  end;

  procedure SetPair(Slot: Integer; Value: Cardinal);
  begin
    Voice[Slot] := Word(Value shr 16);
    Voice[Slot + 1] := Word(Value);
  end;

  procedure ReadPCM(Count: Integer);
  begin
    var Bytes := 1 + Ord(Format = 16);
    var Source := UInt64(Pair($8C));
    var Limit := Pair($8A);
    if Voice[4] <> 0 then
    begin
      var Start := Min(Limit, Pair($34));
      Remaining := Limit - Start;
      Address := Source + UInt64(Start) * UInt64(Bytes);
    end;
    Voice[5] := 0;
    for var I := 4 to Count + 3 do
    begin
      if (Remaining = 0) and (Voice[$81] <> 0) then
      begin
        var LoopStart := Min(Limit, Pair($88));
        Remaining := Limit - LoopStart;
        SetPair($34, LoopStart);
        Address := Source + UInt64(LoopStart) * UInt64(Bytes);
      end;
      if Remaining = 0 then
      begin
        Voice[1] := 1;
        Break;
      end;
      if Bytes = 1 then
        Raw[I] := SmallInt(ShortInt(AuxByte(Address))) * 256
      else
        Raw[I] := SmallInt(Word(AuxByte(Address)) shl 8 or AuxByte(Address + 1));
      Inc(Address, Bytes);
      Dec(Remaining);
      if Remaining = 0 then
        Voice[5] := 1;
    end;
  end;

  procedure ReadAFC(Count: Integer);
  var
    CacheStart, Cached, Previous, Older: Integer;

    procedure DecodeBlock;
    begin
      var Header := AuxByte(Address);
      var Width := 4;
      if Format = 5 then
        Width := 2;
      var Scale := 1 shl (Header shr 4);
      var Predictor := (Header and $F) * 2;
      for var I := 0 to 15 do
      begin
        var Bit := 8 + I * Width;
        var Code := Integer(AuxByte(Address + Cardinal(Bit div 8)) shr (8 - Width - (Bit and 7))) and ((1 shl Width) - 1);
        if Code >= 1 shl (Width - 1) then
          Dec(Code, 1 shl Width);
        var Sample := ClampPCM(FixedShift(Int64(Code * Scale) * (1 shl (15 - Width)) +
            FAFC[Predictor] * Int64(Previous) + FAFC[Predictor + 1] * Int64(Older), 11));
        Voice[$58 + I] := Word(Sample);
        Older := Previous;
        Previous := Sample;
      end;
      Inc(Address, Format);
    end;

  begin
    var Limit := Pair($8A);
    if Voice[4] <> 0 then
    begin
      Address := Pair($8C);
      Remaining := Limit;
      Voice[$32] := 0;
      Voice[$66] := 0;
      Voice[$67] := 0;
    end;
    Cached := Min(16, Voice[$32]);
    CacheStart := 16 - Cached;
    Previous := SmallInt(Voice[$67]);
    Older := SmallInt(Voice[$66]);
    for var I := 4 to Count + 3 do
    begin
      if Cached = 0 then
      begin
        CacheStart := 0;
        if Remaining = 0 then
        begin
          var LoopStart := Pair($88);
          if (Voice[$81] = 0) or (LoopStart >= Limit) then
          begin
            Voice[1] := 1;
            Break;
          end;
          Address := UInt64(Pair($8C)) + UInt64(LoopStart div 16) * Format;
          Remaining := Limit - LoopStart;
          CacheStart := LoopStart and 15;
          Previous := SmallInt(Voice[$82]);
          Older := SmallInt(Voice[$83]);
        end;
        DecodeBlock;
        Cached := Min(Cardinal(16 - CacheStart), Remaining);
        Dec(Remaining, Cached);
      end;
      Raw[I] := SmallInt(Voice[$58 + CacheStart]);
      Inc(CacheStart);
      Dec(Cached);
    end;
    if (Cached <> 0) and (CacheStart + Cached < 16) then
      Move(Voice[$58 + CacheStart], Voice[$68 - Cached], Cached * SizeOf(Word));
    Voice[$32] := Word(Cached);
  end;

  procedure ReadMainPCM(Count: Integer);
  begin
    var Source := Pair($8C);
    var Current := Cardinal(Voice[$34]);
    var EndPoint := Cardinal(Voice[$8A]);
    var Last: SmallInt := 0;
    for var I := 4 to Count + 3 do
    begin
      if Remaining <> 0 then
      begin
        if Current >= EndPoint then
        begin
          Source := Pair($88);
          Current := 0;
        end;
        Last := SmallInt(ReadWord(RAMAddress(Source + Current * 2, 2)));
        Inc(Current);
        Dec(Remaining);
      end
      else
        Voice[1] := 1;
      Raw[I] := Last;
    end;
    Voice[$34] := Word(Current);
    SetPair($8C, Source);
  end;

begin
  Format := Voice[$80];
  Position := Voice[$30];
  Ratio := Voice[2];
  if Voice[6] <> 0 then
  begin
    for var I := 0 to High(Frame) do
      Frame[I] := SmallInt(Voice[$33]);
    Exit;
  end;
  case Format of
    0, 1, 3:
      begin
        for var I := 0 to High(Frame) do
        begin
          case Format of
            0:
              Frame[I] := SmallInt(16384 - Integer(Position shr 15 and 1) * 32768);
            1:
              Frame[I] := SmallInt(Word(Position));
            3:
              Frame[I] := SmallInt(16384 - Ord(Position and $C000 <> 0) * 32768);
          end;
          Inc(Position, Ratio div 2);
        end;
        Voice[$30] := Word(Position);
        Exit;
      end;
    4, 7, 10, 11, 12:
      begin
        var Table := 0;
        case Format of
          4:
            Table := 64;
          11:
            Table := 128;
          12:
            Table := 192;
        end;
        var Phase := Int64(Position) * 64;
        for var I := 0 to High(Frame) do
        begin
          Frame[I] := FWaveTable[Table + Integer(Phase shr 16 and 63)];
          Inc(Phase, Ratio * 32);
          if Format = 10 then
            Inc(Phase, Int64(FBuses[BackRight, I]) * Ratio div 1024);
        end;
        Voice[$30] := Word(Phase shr 6);
        Exit;
      end;
  end;

  Position := Position and $FFF;
  var Count := Integer((Position + FrameSamples * Ratio) shr 12);
  FillChar(Raw[4], Count * SizeOf(SmallInt), 0);
  for var I := 0 to 3 do
    Raw[I] := SmallInt(Voice[$3C + I]);
  Address := Pair($38);
  Remaining := Pair($3A);
  case Format of
    5, 9:
      ReadAFC(Count);
    8, 16:
      ReadPCM(Count);
    33:
      ReadMainPCM(Count);
  else
    raise EGameCubeZeldaDSP.CreateFmt('Unsupported GameCube JAudio sample source %.4x', [Format]);
  end;
  SetPair($38, Cardinal(Address));
  SetPair($3A, Remaining);
  for var I := 0 to High(Frame) do
  begin
    if Ratio >= $4000 then
      Frame[I] := Raw[(Position + Ratio) shr 12]
    else
    begin
      var Tap := (Position and $FC0) shr 4;
      var Start := Position shr 12;
      var Sum: Int64 := 0;
      for var J := 0 to 3 do
        Inc(Sum, Integer(FResample[Tap + J]) * Raw[Start + J]);
      Frame[I] := ClampPCM(FixedShift(Sum, 15));
    end;
    Inc(Position, Ratio);
  end;
  for var I := 0 to 3 do
    Voice[$3C + I] := Word(Raw[(Position shr 12) + I]);
  Voice[$33] := Word(Frame[High(Frame)]);
  Voice[$30] := Word(Position and $FFF);
end;

procedure TGameCubeZeldaDSP.SerializeState(State: TStateArchive);
begin
  State.Field(FPacket, SizeOf(FPacket));
  State.Field(FPacketSize, SizeOf(FPacketSize));
  State.Field(FSyncWords, SizeOf(FSyncWords));
  State.Field(FVoiceIndex, SizeOf(FVoiceIndex));
  State.Field(FVoiceCount, SizeOf(FVoiceCount));
  State.Field(FFrameIndex, SizeOf(FFrameIndex));
  State.Field(FFrameCount, SizeOf(FFrameCount));
  State.Field(FLight, SizeOf(FLight));
  State.Field(FFrameSync, SizeOf(FFrameSync));
  State.Field(FCombinedFilter, SizeOf(FCombinedFilter));
  State.Field(FLoudSurround, SizeOf(FLoudSurround));
  State.Field(FWaitingAck, SizeOf(FWaitingAck));
  State.Field(FVoiceBase, SizeOf(FVoiceBase));
  State.Field(FLeftOut, SizeOf(FLeftOut));
  State.Field(FRightOut, SizeOf(FRightOut));
  State.Field(FOutputGain, SizeOf(FOutputGain));
  State.Field(FResample, SizeOf(FResample));
  State.Field(FWaveTable, SizeOf(FWaveTable));
  State.Field(FSine, SizeOf(FSine));
  State.Field(FAFC, SizeOf(FAFC));
  State.Field(FBuses, SizeOf(FBuses));
  var Count: Integer := FCommands.Count;
  State.Field(Count, SizeOf(Count));
  if State.Loading then
  begin
    if (Count < 0) or (Count > 64) or (FPacket.Count < 0) or
      (FPacket.Count > Length(FPacket.Data)) or
      (FPacketSize < 0) or (FPacketSize > Length(FPacket.Data)) or
      ((FPacketSize <> 0) and (FPacket.Count >= FPacketSize)) or
      (FSyncWords < 0) or (FSyncWords > 2) or
      (FVoiceCount < 0) or (FVoiceCount > VoiceLimit) or
      (FVoiceIndex < 0) or (FVoiceIndex > FVoiceCount) or
      (FFrameCount < 0) or (FFrameCount > 255) or
      (FFrameIndex < 0) or (FFrameIndex > FFrameCount) or
      (UInt64(FVoiceBase) + UInt64(FVoiceCount) * VoiceBytes > UInt64(FRAM.Size)) or
      (UInt64(FLeftOut) + UInt64(FFrameCount - FFrameIndex) * FrameSamples * 2 > UInt64(FRAM.Size)) or
      (UInt64(FRightOut) + UInt64(FFrameCount - FFrameIndex) * FrameSamples * 2 > UInt64(FRAM.Size)) then
      raise EReadError.Create('Invalid GameCube JAudio snapshot state.');
    FCommands.Clear;
    for var Index := 0 to Count - 1 do
    begin
      var Command: TCommand;
      State.Field(Command, SizeOf(Command));
      if (Command.Count < 1) or (Command.Count > Length(Command.Data)) then
        raise EReadError.Create('Invalid GameCube JAudio snapshot state.');
      FCommands.Enqueue(Command);
    end;
  end
  else
    for var Command in FCommands do
    begin
      var Pending := Command;
      State.Field(Pending, SizeOf(Pending));
    end;
end;

end.

