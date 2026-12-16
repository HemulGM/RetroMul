unit GC.Audio;

interface

uses
  System.SysUtils, GC.AX, GC.ZeldaDSP, GC.DSP.LLE, Core.Snapshots,
  GC.Memory.Types;

const
  GameCubePCMBurstSamples = 16;

type
  EGameCubeDSP = class(Exception);

  // Host PCM is interleaved left, right. DSP DMA and the buffered DTK state use right, left.
  TGameCubePCM = reference to procedure(const Samples: array of SmallInt; Rate: Integer);

  TGameCubeDiscAudio = function(out Left, Right: SmallInt): Boolean of object;

  TGameCubeDSPHLE = class
  private
    FRAM: TGameCubeRAM;
    FBeforeRAM: TGameCubeRAMAccess;
    FSendMail: TGameCubeZeldaMail;
    FLoaderCommand, FCodeAddress: Cardinal;
    FCodeLength: Word;
    FBootROM: Boolean;
    FAX: TGameCubeAX;
    FAXActive, FAXWaitingTask: Boolean;
    FAXCommandWords: Word;
    FZelda: TGameCubeZeldaDSP;
    FZeldaActive: Boolean;
    FAuxCode, FGBAPhase, FUploadStep: Byte;
    FActiveSignature, FSuspendedSignature: Cardinal;
    FUploadEntry: Word;
    procedure ProcessGBABootRequest(Address: Cardinal);
    procedure ReceiveAuxMail(Mail: Cardinal; Clock: UInt64);
    procedure ReceiveTaskUpload(Mail: Cardinal; Clock: UInt64);
    procedure StartMicrocode(Entry: Word; Clock: UInt64; SwapTask: Boolean = False);
  public
    constructor Create(const RAM: TGameCubeRAM; const ARAM: TBytes; BeforeRAM: TGameCubeRAMAccess; SendMail: TGameCubeZeldaMail);
    destructor Destroy; override;
    procedure Reset;
    procedure EnterBootROM;
    procedure BeginInitCode;
    procedure ReceiveMail(Mail: Cardinal; Clock: UInt64; var DSPMail: Cardinal);
    procedure SerializeLoader(State: TStateArchive);
    procedure SerializeMode(State: TStateArchive);
    procedure SerializeWork(State: TStateArchive);
  end;

  TGameCubeDSP = class
  private
    type
      TMail = record
        Value: Cardinal;
        Ready: UInt64;
        IRQ: Boolean;
      end;
  private
    FRAM: TGameCubeRAM;
    FARAM: TBytes;
    FBeforeRAM, FBeforeAudioRead: TGameCubeRAMAccess;
    FControl, FInfo, FMode, FRefresh: Word;
    FAudioSource, FARAMMain, FARAMAux, FARAMCount: Cardinal;
    FAudioControl, FAudioRemaining: Word;
    FAudioAddress: Cardinal;
    FAudioNext, FStreamClock: UInt64;
    FStreamControl, FStreamVolume, FStreamCount, FStreamCompare: Cardinal;
    FPCM: TGameCubePCM;
    FDiscAudio: TGameCubeDiscAudio;
    FStreamPhase: Cardinal;
    FStreamLeft, FStreamRight: SmallInt;
    FStreamOutput: array[0..GameCubePCMBurstSamples - 1] of SmallInt;
    FStreamOutputLength: Integer;
    FCPUMail, FDSPMail: Cardinal;
    FARAMFinish, FInitFinish: UInt64;
    FExecution: TGameCubeDSPHLE;
    FLLE: TGameCubeDSPLLE;
    FMailQueue: array[0..1023] of TMail;
    FMailHead, FMailCount: Integer;
    function DMARate: Cardinal;
    function StreamRate: Cardinal;
    procedure ReadDiscSample(Rate: Cardinal);
    procedure PublishPCM(const Samples: array of SmallInt; Rate: Cardinal);
    procedure AdvanceDMA(Clock: UInt64);
    procedure AdvanceStream(Clock: UInt64);
    procedure FlushStreamOutput;
    procedure BeginARAM(Clock: UInt64);
    procedure SendMail(Mail: Cardinal; Clock: UInt64; IRQ: Boolean = True);
    procedure RaiseDSPInterrupt;
    procedure WriteLLEControl(Previous, Value: Word; Clock: UInt64);
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(const RAM: TGameCubeRAM; BeforeRAM: TGameCubeRAMAccess = nil);
    destructor Destroy; override;
    procedure InstallLLE(const IROM, Coef: TBytes; Recompiler: Boolean = False; Threaded: Boolean = False);
    procedure Reset;
    procedure Advance(Clock: UInt64);
    function NextEvent: UInt64;
    function ReadReg(Offset: Cardinal; Clock: UInt64): Word;
    procedure WriteReg(Offset: Cardinal; Value: Word; Clock: UInt64);
    function InterruptPending: Boolean;
    function StreamInterruptPending: Boolean;
    function ReadAI(Offset: Cardinal; Clock: UInt64): Cardinal;
    procedure WriteAI(Offset, Value: Cardinal; Clock: UInt64);
    property BeforeAudioRead: TGameCubeRAMAccess read FBeforeAudioRead write FBeforeAudioRead;
    property PCM: TGameCubePCM read FPCM write FPCM;
    property DiscAudio: TGameCubeDiscAudio read FDiscAudio write FDiscAudio;
  end;

implementation

uses
  System.Classes, System.Math;

const
  CpuClock = 486000000;
  StreamPlay = $01;
  Stream48k = $02;
  StreamMask = $04;
  StreamIRQ = $08;
  StreamReset = $20;
  DMA32k = $40;
  DMAEnable = $8000;
  ARAMSize = 16 * 1024 * 1024;
  ControlReset = $0001;
  ExternalDSPInterrupt = $0002;
  ControlHalt = $0004;
  InterruptAID = $0008;
  InterruptARAM = $0020;
  InterruptDSP = $0080;
  InterruptFlags = InterruptAID or InterruptARAM or InterruptDSP;
  InterruptMasks = InterruptFlags shl 1;
  BusyARAM = $0200;
  InitCode = $0400;
  InitROM = $0800;
  DSPCard = 1;
  DSPGBA = 2;
  GBAWaitRequest = 0;
  GBAWaitAddress = 1;
  GBAWaitTask = 2;
  CardSignature = $65D6CC6F;
  GBASignature = $DD7E72D5;

constructor TGameCubeDSPHLE.Create(const RAM: TGameCubeRAM; const ARAM: TBytes; BeforeRAM: TGameCubeRAMAccess; SendMail: TGameCubeZeldaMail);
begin
  inherited Create;
  FRAM := RAM;
  FBeforeRAM := BeforeRAM;
  FSendMail := SendMail;
  FAX := TGameCubeAX.Create(RAM, ARAM, BeforeRAM);
  FZelda := TGameCubeZeldaDSP.Create(RAM, ARAM, SendMail, BeforeRAM);
end;

destructor TGameCubeDSPHLE.Destroy;
begin
  FZelda.Free;
  FAX.Free;
  inherited;
end;

procedure TGameCubeDSPHLE.Reset;
begin
  EnterBootROM;
  FBootROM := False;
  FCodeAddress := 0;
  FCodeLength := 0;
  FAXWaitingTask := False;
  FAXCommandWords := 0;
end;

procedure TGameCubeDSPHLE.EnterBootROM;
begin
  FLoaderCommand := 0;
  FBootROM := True;
  FAXActive := False;
  FZeldaActive := False;
  FAuxCode := 0;
  FGBAPhase := GBAWaitRequest;
  FUploadStep := 0;
  FUploadEntry := 0;
  FActiveSignature := 0;
  FSuspendedSignature := 0;
end;

procedure TGameCubeDSPHLE.BeginInitCode;
begin
  FBootROM := False;
end;

procedure TGameCubeDSPHLE.StartMicrocode(Entry: Word; Clock: UInt64; SwapTask: Boolean);
begin
  var Address := FCodeAddress and $3FFFFFFF;
  if (FCodeLength = 0) or (UInt64(Address) + FCodeLength > UInt64(FRAM.Size)) then
    raise EGameCubeDSP.CreateFmt('Invalid GameCube DSP microcode range %.8x + %d', [FCodeAddress, FCodeLength]);
  if Assigned(FBeforeRAM) then
    FBeforeRAM(Address, FCodeLength);
  var Signature: Cardinal := 0;
  for var Index := Address to Address + FCodeLength - 1 do
  begin
    Signature := Signature xor FRAM.Data[Index];
    Signature := Signature shl 3 or Signature shr 29;
  end;
  var Resuming := SwapTask and (Signature = FSuspendedSignature);
  if Resuming or not SwapTask then
    FSuspendedSignature := 0
  else if FSuspendedSignature = 0 then
    FSuspendedSignature := FActiveSignature;
  FActiveSignature := Signature;
  FAXActive := TGameCubeAX.Supports(Signature);
  FZeldaActive := TGameCubeZeldaDSP.Supports(Signature);
  FAuxCode := 0;
  case Signature of
    CardSignature:
      FAuxCode := DSPCard;
    GBASignature:
      FAuxCode := DSPGBA;
  end;
  if not (FAXActive or FZeldaActive or (FAuxCode <> 0)) then
    raise EGameCubeDSP.CreateFmt('Unsupported GameCube DSP microcode %.8x (address %.8x, size %d, entry %.4x)', [Signature, FCodeAddress, FCodeLength, Entry]);
  FBootROM := False;
  if Resuming then
    FSendMail($DCD10001, Clock, True)
  else if FAXActive then
  begin
    FAX.Reset(Signature);
    FAXWaitingTask := False;
    FAXCommandWords := 0;
    FSendMail($DCD10000, Clock, True);
  end
  else if FZeldaActive then
    FZelda.Start(Signature, Clock)
  else
  begin
    FGBAPhase := GBAWaitRequest;
    FSendMail($DCD10000, Clock, True);
  end;
end;

// JoyBoot mailbox protocol, based on Dolphin's GBA HLE microcode.
procedure TGameCubeDSPHLE.ProcessGBABootRequest(Address: Cardinal);
begin
  Address := Address and $0FFFFFFF;
  if UInt64(Address) + 20 > Cardinal(FRAM.Size) then
    raise EGameCubeDSP.Create('Invalid GameCube DSP JoyBoot parameters.');
  if Assigned(FBeforeRAM) then
    FBeforeRAM(Address, 20);
  var Challenge := (Cardinal(FRAM.Data[Address + 3]) shl 24) or
    (Cardinal(FRAM.Data[Address + 2]) shl 16) or (Cardinal(FRAM.Data[Address + 1]) shl 8) or
    FRAM.Data[Address];
  var Palette := FRAM.ReadBE32(Address + 4);
  var Speed := ShortInt(Byte(FRAM.ReadBE32(Address + 8)));
  var Length := FRAM.ReadBE32(Address + 12);
  var Dest := FRAM.ReadBE32(Address + 16) and $3FFFFFFF;
  if UInt64(Dest) + 8 > Cardinal(FRAM.Size) then
    raise EGameCubeDSP.Create('Invalid GameCube DSP JoyBoot result address.');

  var PaletteSpeed: Word;
  if Speed < 0 then
    PaletteSpeed := Word((Cardinal((-Integer(Speed) + 2) * 2)) or (Palette shl 4))
  else if Speed = 0 then
    PaletteSpeed := Word((Palette * 2) or $70)
  else
    PaletteSpeed := Word((Cardinal((Speed - 1) * 2)) or (Palette shl 4));

  var Pairs: Word := 0;
  var Payload := ((Length + 7) and not Cardinal(7));
  if Integer(Payload) >= $200 then
    Pairs := Word((Payload - $200) div 8);
  PaletteSpeed := PaletteSpeed or (Pairs and $4000) shr 14;

  var PackedLength := ((Cardinal(Pairs) shl 16 or $3F80) and $3F80FFFF) * 2;
  Inc(PackedLength, (Cardinal(Integer(ShortInt(Byte(PackedLength shr 8)))) and Pairs) shl 16);
  var Mix := (Cardinal(PaletteSpeed and $FF) shl 16) + (PackedLength and $FF0000) +
    ((PackedLength shr 8) and $FFFF00);
  var Auth := (Cardinal(PaletteSpeed) shl 16) or ((Mix shl 8) and $FF000000) or
    (PackedLength shr 16) or $80808080;
  if Auth and $200 <> 0 then
    Auth := Auth xor $6F646573
  else
    Auth := Auth xor $6177614B;
  var Key := Challenge xor $6F646573;
  if Assigned(FBeforeRAM) then
    FBeforeRAM(Dest, 8);
  for var Index := 0 to 3 do
  begin
    var Shift := (3 - Index) * 8;
    FRAM.Data[Dest + Cardinal(Index)] := Byte(Key shr Shift);
    FRAM.Data[Dest + 4 + Cardinal(Index)] := Byte(Auth shr Shift);
  end;
end;

procedure TGameCubeDSPHLE.ReceiveTaskUpload(Mail: Cardinal; Clock: UInt64);
begin
  case FUploadStep of
    4:
      FCodeAddress := Mail;
    5:
      FCodeLength := Word(Mail);
    7:
      FUploadEntry := Word(Mail);
  end;
  Inc(FUploadStep);
  if FUploadStep = 11 then
  begin
    FUploadStep := 0;
    StartMicrocode(FUploadEntry, Clock, True);
  end;
end;

procedure TGameCubeDSPHLE.ReceiveAuxMail(Mail: Cardinal; Clock: UInt64);
begin
  if FAuxCode = DSPCard then
  begin
    FSendMail($DCD10003, Clock, True);
    EnterBootROM;
    FSendMail($8071FEED, Clock, True);
    Exit;
  end;
  case FGBAPhase of
    GBAWaitRequest:
      if Mail = $ABBA0000 then
        FGBAPhase := GBAWaitAddress;
    GBAWaitAddress:
      begin
        ProcessGBABootRequest(Mail);
        FGBAPhase := GBAWaitTask;
        FSendMail($DCD10003, Clock, True);
      end;
    GBAWaitTask:
      case Mail of
        $CDD10001:
          FUploadStep := 1;
        $CDD10002:
          begin
            EnterBootROM;
            FSendMail($8071FEED, Clock, True);
          end;
      end;
  end;
end;

procedure TGameCubeDSPHLE.ReceiveMail(Mail: Cardinal; Clock: UInt64; var DSPMail: Cardinal);
begin
  if FUploadStep <> 0 then
  begin
    ReceiveTaskUpload(Mail, Clock);
    Exit;
  end;
  if FZeldaActive then
  begin
    if not FZelda.Receive(Mail, Clock) then
    begin
      FZeldaActive := False;
      FBootROM := True;
      FSendMail($8071FEED, Clock, True);
    end;
    Exit;
  end;
  if FAXActive then
  begin
    if FAXCommandWords <> 0 then
    begin
      FAX.Execute(Mail, FAXCommandWords);
      FAXCommandWords := 0;
      FAXWaitingTask := True;
      FSendMail($DCD10002, Clock + 2500, True);
    end
    else if FAXWaitingTask then
      case Mail of
        $CDD10000:
          begin
            FAXWaitingTask := False;
            FSendMail($DCD10001, Clock, True);
          end;
        $CDD10001:
          begin
            FAXWaitingTask := False;
            FUploadStep := 1;
          end;
        $CDD10002:
          begin
            EnterBootROM;
            FSendMail($8071FEED, Clock, True);
          end;
        $CDD10003:
          FAXWaitingTask := False;
      else
        raise EGameCubeDSP.CreateFmt('Unsupported GameCube AX task command %.8x', [Mail]);
      end
    else if (Mail and $FFFF0000 = $BABE0000) and (Word(Mail) <> 0) then
      FAXCommandWords := Word(Mail)
    else
      raise EGameCubeDSP.CreateFmt('Invalid GameCube AX command list mail %.8x', [Mail]);
    Exit;
  end;
  if FAuxCode <> 0 then
  begin
    ReceiveAuxMail(Mail, Clock);
    Exit;
  end;
  if not FBootROM then
    raise EGameCubeDSP.CreateFmt('Unsupported GameCube DSP mailbox command %.8x', [Mail]);
  if FLoaderCommand = 0 then
  begin
    if Mail and $FFFF0000 = $80F30000 then
      FLoaderCommand := Mail
    else
      DSPMail := $FEEE0000 or (Mail and $FFFF);
    Exit;
  end;
  var Command := FLoaderCommand;
  FLoaderCommand := 0;
  case Command of
    $80F3A001:
      FCodeAddress := Mail;
    $80F3A002:
      FCodeLength := Word(Mail);
    $80F3B002, $80F3C002:
      ;
    $80F3D001:
      StartMicrocode(Word(Mail), Clock);
  else
    raise EGameCubeDSP.CreateFmt('Unsupported GameCube DSP boot command %.8x', [Command]);
  end;
end;

procedure TGameCubeDSPHLE.SerializeLoader(State: TStateArchive);
begin
  State.Field(FLoaderCommand, SizeOf(FLoaderCommand));
  State.Field(FCodeAddress, SizeOf(FCodeAddress));
  State.Field(FCodeLength, SizeOf(FCodeLength));
end;

procedure TGameCubeDSPHLE.SerializeMode(State: TStateArchive);
begin
  State.Field(FBootROM, SizeOf(FBootROM));
  State.Field(FAXActive, SizeOf(FAXActive));
  State.Field(FAXWaitingTask, SizeOf(FAXWaitingTask));
  State.Field(FAXCommandWords, SizeOf(FAXCommandWords));
  State.Field(FZeldaActive, SizeOf(FZeldaActive));
  if State.Version >= 17 then
  begin
    State.Field(FAuxCode, SizeOf(FAuxCode));
    State.Field(FGBAPhase, SizeOf(FGBAPhase));
    State.Field(FUploadStep, SizeOf(FUploadStep));
    State.Field(FUploadEntry, SizeOf(FUploadEntry));
    State.Field(FActiveSignature, SizeOf(FActiveSignature));
    State.Field(FSuspendedSignature, SizeOf(FSuspendedSignature));
  end
  else if State.Loading then
  begin
    FAuxCode := 0;
    FGBAPhase := GBAWaitRequest;
    FUploadStep := 0;
    FUploadEntry := 0;
    FActiveSignature := 0;
    FSuspendedSignature := 0;
  end;
  if State.Loading and ((FAuxCode > DSPGBA) or (FGBAPhase > GBAWaitTask) or (FUploadStep > 10) or
    (Ord(FAXActive) + Ord(FZeldaActive) + Ord(FAuxCode <> 0) > 1)) then
    raise EReadError.Create('Invalid GameCube DSP snapshot state.');
end;

procedure TGameCubeDSPHLE.SerializeWork(State: TStateArchive);
begin
  FAX.SerializeState(State);
  FZelda.SerializeState(State);
end;

constructor TGameCubeDSP.Create(const RAM: TGameCubeRAM; BeforeRAM: TGameCubeRAMAccess);
begin
  inherited Create;
  FRAM := RAM;
  FBeforeRAM := BeforeRAM;
  SetLength(FARAM, ARAMSize);
  FExecution := TGameCubeDSPHLE.Create(FRAM, FARAM, FBeforeRAM, SendMail);
  Reset;
end;

destructor TGameCubeDSP.Destroy;
begin
  FLLE.Free;
  FExecution.Free;
  inherited;
end;

procedure TGameCubeDSP.InstallLLE(const IROM, Coef: TBytes; Recompiler, Threaded: Boolean);
begin
  var DSP := TGameCubeDSPLLE.Create(FRAM, FARAM, IROM, Coef, @FCPUMail, @FDSPMail,
    FBeforeRAM, RaiseDSPInterrupt, Recompiler, Threaded);
  FLLE.Free;
  FLLE := DSP;
end;

procedure TGameCubeDSP.RaiseDSPInterrupt;
begin
  FControl := FControl or InterruptDSP;
end;

procedure TGameCubeDSP.WriteLLEControl(Previous, Value: Word; Clock: UInt64);
begin
  if Value and ControlReset <> 0 then
  begin
    FCPUMail := 0;
    FDSPMail := 0;
    FInitFinish := 0;
    FControl := FControl and not Word(InitCode);
    FLLE.ResetProcessor(Clock, False);
  end;
  if (Previous and InitROM <> 0) and (Value and InitROM = 0) then
  begin
    FLLE.ResetProcessor(Clock, True);
    FInitFinish := Clock + 1560;
    FControl := FControl or InitCode;
  end;
  if Value and ExternalDSPInterrupt <> 0 then
    FLLE.RequestInterrupt;
  FLLE.SetHalt(Value and ControlHalt <> 0, Clock);
end;

procedure TGameCubeDSP.Reset;
begin
  FControl := ControlHalt;
  FInfo := $03;
  FMode := 1;
  FRefresh := 156;
  FAudioSource := 0;
  FAudioControl := 0;
  FAudioRemaining := 0;
  FAudioAddress := 0;
  FAudioNext := 0;
  FStreamClock := 0;
  FStreamControl := Stream48k or DMA32k;
  FStreamVolume := 0;
  FStreamCount := 0;
  FStreamCompare := 0;
  FStreamPhase := 0;
  FStreamLeft := 0;
  FStreamRight := 0;
  FStreamOutputLength := 0;
  FARAMMain := 0;
  FARAMAux := 0;
  FARAMCount := 0;
  FCPUMail := 0;
  FDSPMail := 0;
  FARAMFinish := 0;
  FInitFinish := 0;
  FExecution.Reset;
  if FLLE <> nil then
    FLLE.Reset;
  FMailHead := 0;
  FMailCount := 0;
  FillChar(FARAM[0], Length(FARAM), 0);
end;

procedure TGameCubeDSP.BeginARAM(Clock: UInt64);
begin
  var Main := FARAMMain;
  var Aux := FARAMAux;
  var Count := FARAMCount and $03FFFFE0;
  var ToMain := FARAMCount and $80000000 <> 0;
  var Available: Cardinal := 0;
  if Main < Cardinal(FRAM.Size) then
    Available := Min(Count, Cardinal(FRAM.Size) - Main);
  if Assigned(FBeforeRAM) then
    FBeforeRAM(Main, Available);
  if Available <> 0 then
    if ToMain then
    begin
      var Mapped: Cardinal := 0;
      if Aux < ARAMSize then
        Mapped := Min(Available, Cardinal(ARAMSize) - Aux);
      if Mapped <> 0 then
        Move(FARAM[Aux], FRAM.Data[Main], Mapped);
      if Available > Mapped then
        FillChar(FRAM.Data[Main + Mapped], Available - Mapped, 0);
    end
    else if Aux < ARAMSize then
    begin
      var Mapped := Min(Available, Cardinal(ARAMSize) - Aux);
      Move(FRAM.Data[Main], FARAM[Aux], Mapped);
      if (FInfo and $F = 4) and (Aux < $400000) then
        Move(FRAM.Data[Main], FARAM[Aux + $400000], Min(Mapped, Cardinal($400000) - Aux));
    end;
  FARAMMain := (Main + Count) and $03FFFFE0;
  FARAMAux := (Aux + Count) and $03FFFFE0;
  FARAMCount := FARAMCount and $80000000;
  FControl := FControl or BusyARAM;
  FARAMFinish := Clock + Max(UInt64(1), UInt64(Count shr 5) * 246);
end;

function TGameCubeDSP.DMARate: Cardinal;
begin
  if FStreamControl and DMA32k <> 0 then
    Exit(32000);
  Result := 48000;
end;

function TGameCubeDSP.StreamRate: Cardinal;
begin
  if FStreamControl and Stream48k <> 0 then
    Exit(48000);
  Result := 32000;
end;

procedure TGameCubeDSP.ReadDiscSample(Rate: Cardinal);
begin
  Inc(FStreamPhase, StreamRate);
  while FStreamPhase >= Rate do
  begin
    Dec(FStreamPhase, Rate);
    FDiscAudio(FStreamLeft, FStreamRight);
  end;
end;

procedure TGameCubeDSP.PublishPCM(const Samples: array of SmallInt; Rate: Cardinal);
begin
  var PCM: array[0..GameCubePCMBurstSamples - 1] of SmallInt;
  for var Index := 0 to High(Samples) do
    PCM[Index] := Samples[Index xor 1];
  FPCM(Slice(PCM, Length(Samples)), Rate);
end;

procedure TGameCubeDSP.AdvanceDMA(Clock: UInt64);
var
  Samples: array[0..GameCubePCMBurstSamples - 1] of SmallInt;
begin
  if (FAudioNext = 0) or (Clock < FAudioNext) then
    Exit;
  var Rate := DMARate;
  var Period := UInt64(CpuClock) * 8 div Rate;
  var HasDiscAudio := Assigned(FDiscAudio) and (FStreamControl and StreamPlay <> 0);
  repeat
    if Assigned(FPCM) then
    begin
      FillChar(Samples, SizeOf(Samples), 0);
      if FAudioAddress <= Cardinal(FRAM.Size - SizeOf(Samples)) then
      begin
        if Assigned(FBeforeAudioRead) then
          FBeforeAudioRead(FAudioAddress, SizeOf(Samples))
        else if Assigned(FBeforeRAM) then
          FBeforeRAM(FAudioAddress, SizeOf(Samples));
        for var Sample := 0 to High(Samples) do
        begin
          var Address := FAudioAddress + Cardinal(Sample * 2);
          Samples[Sample] := SmallInt(Word(Word(FRAM.Data[Address]) shl 8 or FRAM.Data[Address + 1]));
        end;
      end;
    end;
    if HasDiscAudio then
      for var Frame := 0 to 7 do
      begin
        ReadDiscSample(Rate);
        if Assigned(FPCM) then
        begin
          var R := Samples[Frame * 2] + Integer(FStreamRight) * Integer(Byte(FStreamVolume shr 8)) div 255;
          var L := Samples[Frame * 2 + 1] + Integer(FStreamLeft) * Integer(Byte(FStreamVolume)) div 255;
          Samples[Frame * 2] := SmallInt(EnsureRange(R, -32768, 32767));
          Samples[Frame * 2 + 1] := SmallInt(EnsureRange(L, -32768, 32767));
        end;
      end;
    if Assigned(FPCM) then
      PublishPCM(Samples, Rate);
    Inc(FAudioAddress, 32);
    Dec(FAudioRemaining);
    if FAudioRemaining = 0 then
    begin
      FControl := FControl or InterruptAID;
      FAudioAddress := FAudioSource;
      FAudioRemaining := FAudioControl and $7FFF;
      if FAudioRemaining = 0 then
      begin
        FAudioNext := 0;
        Exit;
      end;
    end;
    Inc(FAudioNext, Period);
  until Clock < FAudioNext;
end;

procedure TGameCubeDSP.FlushStreamOutput;
begin
  if (FStreamOutputLength <> 0) and Assigned(FPCM) then
    PublishPCM(Slice(FStreamOutput, FStreamOutputLength), StreamRate);
  FStreamOutputLength := 0;
end;

procedure TGameCubeDSP.AdvanceStream(Clock: UInt64);
begin
  if (FStreamControl and StreamPlay = 0) or (Clock <= FStreamClock) then
    Exit;
  var Rate := StreamRate;
  var Period := CpuClock div Rate;
  var Steps := (Clock - FStreamClock) div Period;
  if Steps = 0 then
    Exit;
  Inc(FStreamClock, Steps * Period);
  var Distance := (UInt64(FStreamCompare) + UInt64($100000000) - FStreamCount) and $FFFFFFFF;
  if (Distance <> 0) and (Distance <= Steps) then
    FStreamControl := FStreamControl or StreamIRQ;
  FStreamCount := Cardinal((UInt64(FStreamCount) + Steps) and $FFFFFFFF);
  if (FAudioNext = 0) and Assigned(FDiscAudio) then
    while Steps <> 0 do
    begin
      if FDiscAudio(FStreamLeft, FStreamRight) and Assigned(FPCM) then
      begin
        FStreamOutput[FStreamOutputLength] := SmallInt(Integer(FStreamRight) * Integer(Byte(FStreamVolume shr 8)) div 255);
        FStreamOutput[FStreamOutputLength + 1] := SmallInt(Integer(FStreamLeft) * Integer(Byte(FStreamVolume)) div 255);
        Inc(FStreamOutputLength, 2);
        if FStreamOutputLength = Length(FStreamOutput) then
        begin
          PublishPCM(FStreamOutput, Rate);
          FStreamOutputLength := 0;
        end;
      end
      else if FStreamOutputLength <> 0 then
        FlushStreamOutput;
      Dec(Steps);
    end;
end;

function TGameCubeDSP.ReadAI(Offset: Cardinal; Clock: UInt64): Cardinal;
begin
  Advance(Clock);
  case Offset of
    $00:
      Result := FStreamControl;
    $04:
      Result := FStreamVolume;
    $08:
      Result := FStreamCount;
    $0C:
      Result := FStreamCompare;
  else
    Result := 0;
  end;
end;

procedure TGameCubeDSP.WriteAI(Offset, Value: Cardinal; Clock: UInt64);
begin
  Advance(Clock);
  case Offset of
    $00:
      begin
        if ((FStreamControl xor Value) and (StreamPlay or Stream48k) <> 0) or
          (Value and StreamReset <> 0) then
        begin
          FlushStreamOutput;
          FStreamClock := Clock;
          FStreamPhase := 0;
          FStreamLeft := 0;
          FStreamRight := 0;
        end;
        if Value and StreamReset <> 0 then
          FStreamCount := 0;
        FStreamControl := (FStreamControl and StreamIRQ and not Value) or (Value and $57);
      end;
    $04:
      FStreamVolume := Value and $FFFF;
    $08:
      begin
        FStreamCount := Value;
        FStreamClock := Clock;
      end;
    $0C:
      FStreamCompare := Value;
  end;
end;

function TGameCubeDSP.StreamInterruptPending: Boolean;
begin
  Result := FStreamControl and (StreamMask or StreamIRQ) = (StreamMask or StreamIRQ);
end;

function TGameCubeDSP.NextEvent: UInt64;
begin
  Result := High(UInt64);
  if FLLE <> nil then
    Result := FLLE.NextEvent;
  if FAudioNext <> 0 then
    Result := Min(Result, FAudioNext);
  if FARAMFinish <> 0 then
    Result := Min(Result, FARAMFinish);
  if FInitFinish <> 0 then
    Result := Min(Result, FInitFinish);
  if (FMailCount <> 0) and (FDSPMail shr 31 = 0) then
    Result := Min(Result, FMailQueue[FMailHead].Ready);
  if FStreamControl and StreamPlay <> 0 then
  begin
    var Period := UInt64(CpuClock div StreamRate);
    var Distance := (UInt64(FStreamCompare) + UInt64($100000000) - FStreamCount) and $FFFFFFFF;
    if (Distance <> 0) and (FStreamControl and StreamIRQ = 0) then
      Result := Min(Result, FStreamClock + Distance * Period);
    if (FAudioNext = 0) and Assigned(FDiscAudio) then
      Result := Min(Result, FStreamClock + UInt64(GameCubePCMBurstSamples div 2) * Period);
  end;
end;

procedure TGameCubeDSP.Advance(Clock: UInt64);
begin
  if FLLE <> nil then
  begin
    FLLE.Advance(Clock);
    if FLLE.Halted then
      FControl := FControl or ControlHalt;
  end;
  AdvanceDMA(Clock);
  AdvanceStream(Clock);
  if (FARAMFinish <> 0) and (Clock >= FARAMFinish) then
  begin
    FARAMFinish := 0;
    FControl := (FControl and not Word(BusyARAM)) or InterruptARAM;
  end;
  if (FInitFinish <> 0) and (Clock >= FInitFinish) then
  begin
    FInitFinish := 0;
    FControl := FControl and not Word(InitCode);
    if FLLE = nil then
      FDSPMail := $80544348;
  end;
  if (FMailCount <> 0) and (FDSPMail shr 31 = 0) and (Clock >= FMailQueue[FMailHead].Ready) then
  begin
    FDSPMail := FMailQueue[FMailHead].Value;
    if FMailQueue[FMailHead].IRQ then
      FControl := FControl or InterruptDSP;
    FMailHead := (FMailHead + 1) and High(FMailQueue);
    Dec(FMailCount);
  end;
end;

procedure TGameCubeDSP.SendMail(Mail: Cardinal; Clock: UInt64; IRQ: Boolean);
begin
  if Mail = 0 then
  begin
    if IRQ then
      FControl := FControl or InterruptDSP;
    Exit;
  end;
  if FMailCount = Length(FMailQueue) then
    raise EGameCubeDSP.Create('GameCube DSP mailbox queue is full');
  var Tail := (FMailHead + FMailCount) and High(FMailQueue);
  FMailQueue[Tail].Value := Mail;
  FMailQueue[Tail].Ready := Clock;
  FMailQueue[Tail].IRQ := IRQ;
  Inc(FMailCount);
end;

function TGameCubeDSP.ReadReg(Offset: Cardinal; Clock: UInt64): Word;
begin
  Advance(Clock);
  case Offset of
    $00:
      Result := Word(FCPUMail shr 16);
    $02:
      Result := Word(FCPUMail);
    $04:
      Result := Word(FDSPMail shr 16);
    $06:
      begin
        Result := Word(FDSPMail);
        FDSPMail := FDSPMail and $7FFFFFFF;
      end;
    $0A:
      Result := FControl;
    $12:
      Result := FInfo;
    $16:
      Result := FMode;
    $1A:
      Result := FRefresh;
    $20:
      Result := Word(FARAMMain shr 16);
    $22:
      Result := Word(FARAMMain);
    $24:
      Result := Word(FARAMAux shr 16);
    $26:
      Result := Word(FARAMAux);
    $28:
      Result := Word(FARAMCount shr 16);
    $2A:
      Result := Word(FARAMCount);
    $30:
      Result := Word(FAudioSource shr 16);
    $32:
      Result := Word(FAudioSource);
    $36:
      Result := FAudioControl;
    $3A:
      if FAudioRemaining = 0 then
        Result := 0
      else
        Result := FAudioRemaining - 1;
  else
    Result := 0;
  end;
end;

procedure TGameCubeDSP.WriteReg(Offset: Cardinal; Value: Word; Clock: UInt64);
begin
  Advance(Clock);
  case Offset of
    $00:
      FCPUMail := (Cardinal(Value) shl 16) or (FCPUMail and $FFFF);
    $02:
      begin
        FCPUMail := (FCPUMail and $FFFF0000) or Value;
        if FLLE <> nil then
          FCPUMail := FCPUMail or $80000000
        else
        begin
          var Mail := FCPUMail;
          FCPUMail := FCPUMail and $7FFFFFFF;
          FExecution.ReceiveMail(Mail, Clock, FDSPMail);
        end;
      end;
    $0A:
      begin
        var Old := FControl;
        FControl := (Old and (BusyARAM or InitCode or InterruptFlags) and
          not (Value and InterruptFlags)) or (Value and (InterruptMasks or ControlHalt or InitROM));
        if FLLE <> nil then
        begin
          WriteLLEControl(Old, Value, Clock);
          Exit;
        end;
        if Value and ControlReset <> 0 then
        begin
          FCPUMail := 0;
          FDSPMail := $8071FEED;
          FInitFinish := 0;
          FExecution.EnterBootROM;
          FMailCount := 0;
          FAudioControl := 0;
          FAudioRemaining := 0;
          FAudioNext := 0;
        end;
        if (Old and InitROM <> 0) and (Value and InitROM = 0) then
        begin
          FExecution.BeginInitCode;
          FDSPMail := 0;
          FInitFinish := Clock + 1560;
          FControl := FControl or InitCode;
        end;
      end;
    $12:
      FInfo := Value and $7F;
    $16:
      ;
    $1A:
      FRefresh := Value and $7FF;
    $20:
      FARAMMain := (Cardinal(Value and $3FF) shl 16) or (FARAMMain and $FFE0);
    $22:
      FARAMMain := (FARAMMain and $03FF0000) or (Value and $FFE0);
    $24:
      FARAMAux := (Cardinal(Value and $3FF) shl 16) or (FARAMAux and $FFE0);
    $26:
      FARAMAux := (FARAMAux and $03FF0000) or (Value and $FFE0);
    $28:
      FARAMCount := (Cardinal(Value and $83FF) shl 16) or (FARAMCount and $FFE0);
    $2A:
      begin
        FARAMCount := (FARAMCount and $83FF0000) or (Value and $FFE0);
        BeginARAM(Clock);
      end;
    $30:
      FAudioSource := (Cardinal(Value and $3FF) shl 16) or (FAudioSource and $FFE0);
    $32:
      FAudioSource := (FAudioSource and $03FF0000) or (Value and $FFE0);
    $36:
      begin
        FAudioControl := Value;
        if Value and DMAEnable = 0 then
        begin
          FAudioNext := 0;
          FAudioRemaining := 0;
        end
        else if FAudioNext = 0 then
        begin
          FAudioAddress := FAudioSource;
          FAudioRemaining := Value and $7FFF;
          if FAudioRemaining <> 0 then
          begin
            FlushStreamOutput;
            FAudioNext := Clock + UInt64(CpuClock) * 8 div DMARate;
          end;
        end;
      end;
  end;
end;

function TGameCubeDSP.InterruptPending: Boolean;
begin
  Result := (FControl and (FControl shr 1) and InterruptFlags) <> 0;
end;

procedure TGameCubeDSP.SerializeState(State: TStateArchive);
begin
  State.Field(FControl, SizeOf(FControl));
  State.Field(FInfo, SizeOf(FInfo));
  State.Field(FMode, SizeOf(FMode));
  State.Field(FRefresh, SizeOf(FRefresh));
  State.Field(FAudioSource, SizeOf(FAudioSource));
  State.Field(FARAMMain, SizeOf(FARAMMain));
  State.Field(FARAMAux, SizeOf(FARAMAux));
  State.Field(FARAMCount, SizeOf(FARAMCount));
  State.Field(FAudioControl, SizeOf(FAudioControl));
  State.Field(FAudioRemaining, SizeOf(FAudioRemaining));
  State.Field(FAudioAddress, SizeOf(FAudioAddress));
  State.Field(FAudioNext, SizeOf(FAudioNext));
  State.Field(FStreamClock, SizeOf(FStreamClock));
  State.Field(FStreamControl, SizeOf(FStreamControl));
  State.Field(FStreamVolume, SizeOf(FStreamVolume));
  State.Field(FStreamCount, SizeOf(FStreamCount));
  State.Field(FStreamCompare, SizeOf(FStreamCompare));
  State.Field(FStreamPhase, SizeOf(FStreamPhase));
  State.Field(FStreamLeft, SizeOf(FStreamLeft));
  State.Field(FStreamRight, SizeOf(FStreamRight));
  State.Field(FStreamOutput, SizeOf(FStreamOutput));
  State.Field(FStreamOutputLength, SizeOf(FStreamOutputLength));
  State.Field(FCPUMail, SizeOf(FCPUMail));
  State.Field(FDSPMail, SizeOf(FDSPMail));
  FExecution.SerializeLoader(State);
  State.Field(FARAMFinish, SizeOf(FARAMFinish));
  State.Field(FInitFinish, SizeOf(FInitFinish));
  FExecution.SerializeMode(State);
  State.Field(FMailCount, SizeOf(FMailCount));
  if State.Loading then
  begin
    if (FMailCount < 0) or (FMailCount > Length(FMailQueue)) or
      (FStreamOutputLength < 0) or (FStreamOutputLength >= Length(FStreamOutput)) or
      Odd(FStreamOutputLength) or
      (FAudioRemaining = 0) and (FAudioNext <> 0) then
      raise EReadError.Create('Invalid GameCube DSP snapshot state.');
    FMailHead := 0;
  end;
  for var Index := 0 to FMailCount - 1 do
  begin
    var Slot := (FMailHead + Index) and High(FMailQueue);
    State.Field(FMailQueue[Slot].Value, SizeOf(FMailQueue[Slot].Value));
    State.Field(FMailQueue[Slot].Ready, SizeOf(FMailQueue[Slot].Ready));
    State.Field(FMailQueue[Slot].IRQ, SizeOf(FMailQueue[Slot].IRQ));
  end;
  State.Field(FARAM[0], Length(FARAM));
  FExecution.SerializeWork(State);
  if State.Version >= 12 then
  begin
    var Mode := Byte(Ord(FLLE <> nil));
    State.Field(Mode, SizeOf(Mode));
    if Mode <> Byte(Ord(FLLE <> nil)) then
      raise EReadError.Create('GameCube snapshot requires a different DSP mode.');
    if FLLE <> nil then
      FLLE.SerializeState(State);
  end
  else if FLLE <> nil then
    raise EReadError.Create('This GameCube snapshot version does not contain DSP LLE state.');
end;

end.

