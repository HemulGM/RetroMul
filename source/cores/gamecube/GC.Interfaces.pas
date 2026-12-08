unit GC.Interfaces;

interface

uses
  System.Classes, System.SysUtils, GC.Disc, Core.Snapshots;

const
  GameCubeRAMPageShift = 12;

type
  PGameCubeRAMVersions = ^TGameCubeRAMVersions;

  TGameCubeRAMVersions = record
    Pages: TArray<UInt64>;
    Global: UInt64;
    procedure MarkPage(Address: Cardinal); inline;
    procedure MarkRange(Address, Count: Cardinal);
    function TextureVersion(Address, Count: Cardinal): UInt64;
  end;

  TGameCubeRAMRange = record
    First, Limit: Cardinal;
    function Intersects(Address, Count: Cardinal): Boolean; inline;
  end;

  PGameCubeRAMRange = ^TGameCubeRAMRange;

  TGameCubeRAMAccess = procedure(Address, Count: Cardinal) of object;

  TGameCubeDiscInterface = class
  private
    type
      TDiscCommand = record
        Opcode, Offset, Length, DMAAddress, DMALength: Cardinal;
      end;
  private
    FRAM: TBytes;
    FBeforeRAM: TGameCubeRAMAccess;
    FDisc: TGameCubeDisc;
    FRegs: array[0..8] of Cardinal;
    FError: Cardinal;
    FCommand: TDiscCommand;
    FCommandDeadline: UInt64;
    FStreamEnabled, FStreaming, FStopAtEnd: Boolean;
    FStreamStart, FQueuedStart, FStreamPosition: Int64;
    FStreamLength, FQueuedLength: Cardinal;
    FStreamSample: Integer;
    FStreamBlock: array[0..31] of Byte;
    FStreamCache: array[0..$7FFF] of Byte;
    FStreamCacheStart: Int64;
    FStreamCacheSize: Integer;
    FLastSample, FPreviousSample: array[0..1] of Integer;
    procedure StartTrack;
    procedure ReadStreamBlock;
    procedure Fail(Code: Cardinal);
    procedure BeginCommand(Clock: UInt64);
    procedure Execute;
  public
    procedure SerializeState(State: TStateArchive);
    constructor Create(Disc: TGameCubeDisc; const RAM: TBytes; BeforeRAM: TGameCubeRAMAccess = nil);
    procedure Reset;
    function ReadReg(Offset: Cardinal): Cardinal;
    procedure WriteReg(Offset, Value: Cardinal; Clock: UInt64);
    procedure Advance(Clock: UInt64);
    function InterruptPending: Boolean;
    function ReadAudio(out Left, Right: SmallInt): Boolean;
  end;

  TGameCubeControllerKind = (Pad, SpeedForce, Bongos, DanceMat, Keyboard, WaveBird);

  TGameCubeKeyboardKeys = packed array[0..2] of Byte;

  TGameCubePadState = record
    Connected: Boolean;
    Buttons: Word;
    StickX, StickY, CStickX, CStickY, TriggerL, TriggerR: Byte;
  end;

  TGameCubePadOrigin = packed record
    StickX, StickY, CStickX, CStickY, TriggerL, TriggerR: Byte;
  end;

  TGameCubeMotorSample = record
    Elapsed: UInt64;
    OnTicks, StrengthTicks: array[0..3] of UInt64;
    Strength: array[0..3] of Byte;
    Motors, Stopped: Byte;
  end;

  TGameCubeSerialInterface = class
  private
    FRegs: array[0..15] of Cardinal;
    FBuffer: array[0..31] of Cardinal;
    FPads: array[0..3] of TGameCubePadState;
    FDevices: array[0..3] of TGameCubeControllerKind;
    FKeyboardKeys: array[0..3] of TGameCubeKeyboardKeys;
    FKeyboardSequence: array[0..3] of Byte;
    FWaveBirdIds: array[0..3] of Word;
    FWaveBirdReceived, FWaveBirdFixed: Byte;
    FNextPollAt: UInt64;
    FPollInterval: Cardinal;
    FPollsLeft, FPollingPorts: Byte;
    FPendingInput: array[0..3, 0..1] of Cardinal;
    FInputLocked, FInputWaiting: Byte;
    FAnalogModes: array[0..3] of Byte;
    FOrigins: array[0..3] of TGameCubePadOrigin;
    FOriginComboAt: array[0..3] of UInt64;
    FOriginPending: Byte;
    FMotors: Byte;
    FMotorStrength: array[0..3] of Byte;
    FMotorClock: UInt64;
    FMotorSample: TGameCubeMotorSample;
    procedure Poll(Clock: UInt64);
    procedure PublishInput(Port: Integer);
    procedure Transfer(Clock: UInt64);
    procedure SetTransferError(Flag: Cardinal);
    procedure WriteResponse(const Words: array of Cardinal; Count: Integer);
    procedure SendPadCommand(Port: Integer; Command: Cardinal; Polling: Boolean; Clock: UInt64);
    procedure ResetOrigin(Port: Integer);
    procedure CaptureOrigin(Port: Integer);
    procedure CheckOriginCombo(Port: Integer; Clock: UInt64);
    procedure SetMotor(Port: Integer; Strength: Byte; HardStop: Boolean; Clock: UInt64);
    procedure AccumulateMotors(Clock: UInt64);
    procedure RefreshReady;
    function PadForReport(Port: Integer): TGameCubePadState;
    function WaveBirdIdentity(Port: Integer): Cardinal;
    function PackStick(Port: Integer): Cardinal;
    function PackTriggers(Port: Integer): Cardinal;
    procedure ReadKeyboard(Port: Integer; out First, Second: Cardinal);
    procedure ReadController(Port: Integer; WheelReport: Boolean; Clock: UInt64; out First, Second: Cardinal);
  public
    constructor Create;
    procedure Reset;
    procedure SerializeState(State: TStateArchive);
    procedure UpdatePad(Port: Integer; const State: TGameCubePadState; Clock: UInt64; Device: TGameCubeControllerKind = TGameCubeControllerKind.Pad);
    procedure UpdateKeyboard(Port: Integer; const Keys: TGameCubeKeyboardKeys; Clock: UInt64);
    procedure ResetMotorSample(Clock: UInt64);
    function TakeMotorSample(Clock: UInt64): TGameCubeMotorSample;
    procedure BeginPollField(Clock: UInt64; HalfLineClocks: Cardinal);
    procedure CancelPolling;
    procedure PollUntil(Clock: UInt64);
    function ReadReg(Offset: Cardinal): Cardinal;
    procedure WriteReg(Offset, Value: Cardinal; Clock: UInt64);
    function InterruptPending: Boolean;
    property NextPollAt: UInt64 read FNextPollAt;
  end;

implementation

uses
  System.Math, HW.Arithmetic;

const
  DiscStatus = 0;
  DiscCover = 1;
  DiscCommand0 = 2;
  DiscCommand1 = 3;
  DiscCommand2 = 4;
  DiscDmaAddress = 5;
  DiscDmaLength = 6;
  DiscControl = 7;
  DiscImmediate = 8;
  DiscErrorFlag = $04;
  DiscComplete = $10;
  DiscBreak = $40;
  DiscStatusFlags = DiscErrorFlag or DiscComplete or DiscBreak;
  DiscStatusMasks = DiscStatusFlags shr 1;
  DiscStart = 1;
  DiscStreamBlockSamples = 28;
  DiscCommandLatency = 145800; // 0.3 ms at the GameCube CPU clock.
  DiscTicksPerByte = 486000000 div (3 * 1024 * 1024);
  SerialPoll = 12;
  SerialControl = 13;
  SerialStatus = 14;
  SerialReady = $20202020;
  SerialWritePending = $10101010;
  SerialSendCommands = Cardinal($80000000);
  SerialTransferComplete = $80000000;
  SerialTransferInterrupt = $40000000;
  SerialError = $20000000;
  SerialPollComplete = $10000000;
  SerialPollInterrupt = $08000000;
  SerialPollPorts = $F0;
  SerialMinimumPollLines = 7;
  SerialFirstResponseHalfLines = 15;
  SerialInputError = $80000000;
  SerialInputErrorLatched = $40000000;
  SerialUnderrun = $01;
  SerialOverrun = $02;
  SerialNoResponse = Cardinal($08);
  PadUseOrigin = $0080;
  PadOriginChanged = $2000;
  PadOriginCombo = $1C00;
  PadOriginComboTicks = UInt64(3) * 486000000;
  WheelCommand = $30;
  WheelDeviceId = $08000000;
  WheelPedalsPresent = $00000800;
  WheelForceMask = $0600;
  WheelForceStop = $0400;
  WheelForceDrive = $0600;
  WheelForceCenter = 128;
  BongosButtons = $1F20; // Start, four drum switches and the digital clap signal
  DanceMatButtons = $131F; // Start, A, B, Z and four directions
  DanceMatDeviceId = $09000300;
  KeyboardDeviceId = $08200000;
  KeyboardCommand = $54;
  WaveBirdProbeCommand = $4D;
  WaveBirdFixCommand = $4E;
  WaveBirdReceiverId = $A8000000; // Wireless GameCube receiver, with no motor.
  WaveBirdSignalReceived = $41000000; // Wireless receive and standard controller.
  WaveBirdOriginValid = $00200000;
  WaveBirdFixedId = $00100000;
  WaveBirdActiveState = $02000000;
  WaveBirdMaxId = $3FF;
  DanceMatAnalogReport = $8080FFFF;

procedure TGameCubeRAMVersions.MarkPage(Address: Cardinal);
begin
  var Page := Address shr GameCubeRAMPageShift;
  if Pages[Page] <> 0 then
    Inc(Pages[Page]);
end;

procedure TGameCubeRAMVersions.MarkRange(Address, Count: Cardinal);
begin
  if Count = 0 then
    Exit;
  var First := Address shr GameCubeRAMPageShift;
  var Last := Cardinal((UInt64(Address) + Count - 1) shr GameCubeRAMPageShift);
  if First >= Cardinal(Length(Pages)) then
    Exit;
  if Last >= Cardinal(Length(Pages)) then
    Last := High(Pages);
  // Some DSP operations expose all of MEM1. Invalidate those in constant time.
  if Last - First >= Cardinal(Length(Pages)) div 2 then
    Inc(Global)
  else
    for var Page := First to Last do
      if Pages[Page] <> 0 then
        Inc(Pages[Page]);
end;

function TGameCubeRAMVersions.TextureVersion(Address, Count: Cardinal): UInt64;
begin
  Result := Global;
  var First := Address shr GameCubeRAMPageShift;
  var Last := (Address + Count - 1) shr GameCubeRAMPageShift;
  // Each covered counter only grows. Their sum changes on any covered write.
  for var Page := First to Last do
  begin
    if Pages[Page] = 0 then
      Pages[Page] := 1;
    Inc(Result, Pages[Page]);
  end;
end;

function TGameCubeRAMRange.Intersects(Address, Count: Cardinal): Boolean;
begin
  Result := (Address < Limit) and (Count <> 0) and (UInt64(Address) + Count > First);
end;

constructor TGameCubeDiscInterface.Create(Disc: TGameCubeDisc; const RAM: TBytes; BeforeRAM: TGameCubeRAMAccess);
begin
  inherited Create;
  FDisc := Disc;
  FRAM := RAM;
  FBeforeRAM := BeforeRAM;
end;

procedure TGameCubeDiscInterface.Reset;
begin
  FillChar(FRegs, SizeOf(FRegs), 0);
  FError := 0;
  FCommandDeadline := 0;
  FStreamEnabled := FDisc.Header[8] <> 0;
  FStreaming := False;
  FStopAtEnd := False;
  FStreamStart := 0;
  FStreamLength := 0;
  FStreamPosition := 0;
  FQueuedStart := 0;
  FQueuedLength := 0;
  FStreamSample := DiscStreamBlockSamples;
  FStreamCacheSize := 0;
end;

function TGameCubeDiscInterface.ReadReg(Offset: Cardinal): Cardinal;
begin
  if Offset = $24 then
    Exit(1);
  Result := FRegs[Offset shr 2];
end;

procedure TGameCubeDiscInterface.WriteReg(Offset, Value: Cardinal; Clock: UInt64);
begin
  if Offset = $24 then
    Exit;
  Advance(Clock);
  var Reg := Offset shr 2;
  case Reg of
    DiscStatus:
      begin
        FRegs[Reg] := (Value and DiscStatusMasks) or
          (FRegs[Reg] and DiscStatusFlags and not Value);
        if (Value and 1 <> 0) and (FCommandDeadline <> 0) then
        begin
          FCommandDeadline := 0;
          FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
          FRegs[Reg] := FRegs[Reg] or DiscBreak;
        end;
      end;
    DiscCover:
      FRegs[Reg] := (Value and 2) or (FRegs[Reg] and 5 and not (Value and 4));
    DiscDmaAddress:
      FRegs[Reg] := Value and $03FFFFE0;
    DiscDmaLength:
      FRegs[Reg] := Value and $03FFFFE0;
    DiscControl:
      begin
        FRegs[Reg] := (Value and 6) or (FRegs[Reg] and DiscStart);
        if (Value and DiscStart <> 0) and (FCommandDeadline = 0) then
          BeginCommand(Clock);
      end;
  else
    FRegs[Reg] := Value;
  end;
end;

procedure TGameCubeDiscInterface.BeginCommand(Clock: UInt64);
begin
  FCommand.Opcode := FRegs[DiscCommand0];
  FCommand.Offset := FRegs[DiscCommand1];
  FCommand.Length := FRegs[DiscCommand2];
  FCommand.DMAAddress := FRegs[DiscDmaAddress];
  FCommand.DMALength := FRegs[DiscDmaLength];
  FRegs[DiscControl] := FRegs[DiscControl] or DiscStart;
  FCommandDeadline := Clock + DiscCommandLatency;
  if (FCommand.Opcode shr 24 = $A8) and (FCommand.Opcode and $FF <> $40) then
    Inc(FCommandDeadline, UInt64(Min(FCommand.Length, FCommand.DMALength)) * DiscTicksPerByte);
end;

procedure TGameCubeDiscInterface.Advance(Clock: UInt64);
begin
  if (FCommandDeadline <> 0) and (Clock >= FCommandDeadline) then
  begin
    FCommandDeadline := 0;
    Execute;
  end;
end;

procedure TGameCubeDiscInterface.Fail(Code: Cardinal);
begin
  FError := Code;
  FRegs[DiscStatus] := FRegs[DiscStatus] or DiscErrorFlag;
end;

procedure TGameCubeDiscInterface.StartTrack;
begin
  FStreamStart := FQueuedStart;
  FStreamLength := FQueuedLength;
  FStreamPosition := FStreamStart;
  FStreamSample := DiscStreamBlockSamples;
  FStreamCacheSize := 0;
  FillChar(FLastSample, SizeOf(FLastSample), 0);
  FillChar(FPreviousSample, SizeOf(FPreviousSample), 0);
  FStreaming := FStreamLength >= SizeOf(FStreamBlock);
end;

procedure TGameCubeDiscInterface.ReadStreamBlock;
begin
  var Offset := FStreamPosition - FStreamCacheStart;
  if (Offset < 0) or (Offset + SizeOf(FStreamBlock) > FStreamCacheSize) then
  begin
    var Available := FStreamStart + FStreamLength - FStreamPosition;
    var Count := Integer(Min(Available, Int64(SizeOf(FStreamCache))));
    Count := Count - Count mod SizeOf(FStreamBlock);
    FStreamCacheSize := 0;
    try
      FDisc.ReadInto(FStreamPosition, FStreamCache, Count);
    except
      on E: EReadError do
      begin
        // A failed read-ahead must not discard a block the drive can still read.
        if Count = SizeOf(FStreamBlock) then
          raise;
        Count := SizeOf(FStreamBlock);
        FDisc.ReadInto(FStreamPosition, FStreamCache, Count);
      end;
    end;
    FStreamCacheStart := FStreamPosition;
    FStreamCacheSize := Count;
    Offset := 0;
  end;
  Move(FStreamCache[Integer(Offset)], FStreamBlock, SizeOf(FStreamBlock));
end;

function TGameCubeDiscInterface.ReadAudio(out Left, Right: SmallInt): Boolean;
const
  CoefficientA: array[0..3] of Integer = (0, 60, 115, 98);
  CoefficientB: array[0..3] of Integer = (0, 0, 52, 55);

  function Decode(Channel: Integer): SmallInt;
  begin
    var Filter := FStreamBlock[Channel] shr 4;
    var Scale := FStreamBlock[Channel] and 15;
    var Nibble := Integer(FStreamBlock[4 + FStreamSample] shr (Channel * 4) and 15);
    if Nibble >= 8 then
      Dec(Nibble, 16);
    var Predicted := 0;
    if Filter < 4 then
      Predicted := EnsureRange(ArithmeticShiftRight(FLastSample[Channel] * CoefficientA[Filter] -
          FPreviousSample[Channel] * CoefficientB[Filter] + 32, 6), -2097152, 2097151);
    FPreviousSample[Channel] := FLastSample[Channel];
    FLastSample[Channel] := Predicted + ArithmeticShiftRight(Nibble * 4096, Scale) * 64;
    Result := SmallInt(EnsureRange(ArithmeticShiftRight(FLastSample[Channel], 6), -32768, 32767));
  end;

begin
  Left := 0;
  Right := 0;
  if not FStreaming then
    Exit(False);
  if FStreamSample = DiscStreamBlockSamples then
  begin
    if FStreamPosition + SizeOf(FStreamBlock) > FStreamStart + FStreamLength then
    begin
      if FStopAtEnd then
      begin
        FStreaming := False;
        FStopAtEnd := False;
        Exit(False);
      end;
      StartTrack;
    end;
    try
      ReadStreamBlock;
    except
      on E: EReadError do
      begin
        FStreaming := False;
        Exit(False);
      end;
    end;
    Inc(FStreamPosition, SizeOf(FStreamBlock));
    FStreamSample := 0;
  end;
  Left := Decode(0);
  Right := Decode(1);
  Inc(FStreamSample);
  Result := True;
end;

procedure TGameCubeDiscInterface.Execute;
const
  DriveInfo: array[0..11] of Byte = (0, 0, 0, 2, $20, 6, 5, $26, $41, 0, 0, 0);
var
  Position: Int64;
  Count, Subcommand: Cardinal;
begin
  var Command := FCommand.Opcode;
  FRegs[DiscControl] := FRegs[DiscControl] and not Cardinal(DiscStart);
  var Dest := FCommand.DMAAddress;
  if Command shr 24 <> $E0 then
    FError := 0;
  case Command shr 24 of
    $12:
      begin
        Count := Min(Cardinal($20), FCommand.DMALength);
        if (Count < SizeOf(DriveInfo)) or (UInt64(Dest) + Count > UInt64(Length(FRAM))) then
        begin
          Fail($052100);
          Exit;
        end;
        if Assigned(FBeforeRAM) then
          FBeforeRAM(Dest, Count);
        FillChar(FRAM[Dest], Count, 0);
        Move(DriveInfo, FRAM[Dest], SizeOf(DriveInfo));
        FRegs[DiscDmaAddress] := Dest + Count;
        FRegs[DiscDmaLength] := FCommand.DMALength - Count;
      end;
    $A8:
      begin
        if Command and $FF = $40 then
        begin
          Position := 0;
          Count := $20;
        end
        else
        begin
          Position := Int64(FCommand.Offset) shl 2;
          Count := FCommand.Length;
        end;
        Count := Min(Count, FCommand.DMALength);
        if UInt64(Dest) + Count > UInt64(Length(FRAM)) then
        begin
          Fail($052100);
          Exit;
        end;
        try
          if Count <> 0 then
            if Assigned(FBeforeRAM) then
              FBeforeRAM(Dest, Count);
          FDisc.ReadInto(Position, FRAM[Dest], Count);
        except
          on E: EReadError do
          begin
            Fail($052100);
            Exit;
          end;
        end;
        FRegs[DiscDmaAddress] := Dest + Count;
        FRegs[DiscDmaLength] := FCommand.DMALength - Count;
      end;
    $AB:
      ;
    $E3:
      FStreaming := False;
    $E0:
      begin
        FRegs[DiscImmediate] := FError;
        FError := 0;
      end;
    $E1, $E2:
      begin
        if not FStreamEnabled then
        begin
          Fail($052001);
          Exit;
        end;
        Subcommand := Command shr 16 and $FF;
        if Command shr 24 = $E1 then
          case Subcommand of
            0:
              begin
                Position := Int64(FCommand.Offset) shl 2;
                Count := FCommand.Length;
                if (Position = 0) and (Count = 0) then
                  FStopAtEnd := FStreaming
                else if (Count < SizeOf(FStreamBlock)) or not FDisc.Contains(Position, Count) then
                begin
                  Fail($052100);
                  Exit;
                end
                else if not FStopAtEnd then
                begin
                  FQueuedStart := Position;
                  FQueuedLength := Count;
                  if not FStreaming then
                    StartTrack;
                end;
              end;
            1:
              begin
                FStreaming := False;
                FStopAtEnd := False;
              end;
          else
            Fail($052401);
            Exit;
          end
        else
          case Subcommand of
            0:
              FRegs[DiscImmediate] := Ord(FStreaming);
            1:
              FRegs[DiscImmediate] := Cardinal((FStreamPosition and not Int64($7FFF)) shr 2);
            2:
              FRegs[DiscImmediate] := Cardinal(FStreamStart shr 2);
            3:
              FRegs[DiscImmediate] := FStreamLength;
          else
            Fail($052401);
            Exit;
          end;
      end;
    $E4:
      begin
        FStreamEnabled := Command and $10000 <> 0;
        if not FStreamEnabled then
          FStreaming := False;
      end;
  else
    Fail($052000);
    Exit;
  end;
  FRegs[DiscStatus] := FRegs[DiscStatus] or DiscComplete;
end;

function TGameCubeDiscInterface.InterruptPending: Boolean;
begin
  Result := ((FRegs[DiscStatus] and DiscStatusFlags) and
    (FRegs[DiscStatus] shl 1)) <> 0;
end;

constructor TGameCubeSerialInterface.Create;
begin
  inherited Create;
  Reset;
end;

procedure TGameCubeSerialInterface.Reset;
begin
  FillChar(FRegs, SizeOf(FRegs), 0);
  FillChar(FBuffer, SizeOf(FBuffer), 0);
  FRegs[SerialPoll] := SerialMinimumPollLines shl 16;
  CancelPolling;
  FInputLocked := 0;
  FInputWaiting := 0;
  FillChar(FPendingInput, SizeOf(FPendingInput), 0);
  FillChar(FKeyboardSequence, SizeOf(FKeyboardSequence), 0);
  for var Port := Low(FPads) to High(FPads) do
    if FDevices[Port] = TGameCubeControllerKind.WaveBird then
    begin
      FAnalogModes[Port] := 3;
      FOriginComboAt[Port] := 0;
      FOriginPending := FOriginPending or Byte(1 shl Port);
    end
    else
      ResetOrigin(Port);
  FMotors := 0;
  FillChar(FMotorStrength, SizeOf(FMotorStrength), 0);
  ResetMotorSample(0);
end;

procedure TGameCubeSerialInterface.BeginPollField(Clock: UInt64; HalfLineClocks: Cardinal);
begin
  var Config := FRegs[SerialPoll];
  FPollingPorts := Byte(Config and SerialPollPorts);
  FPollsLeft := Byte(Config shr 8 and $FF);
  if (FPollingPorts = 0) or (FPollsLeft = 0) then
  begin
    CancelPolling;
    Exit;
  end;
  FPollInterval := 2 * Cardinal(Max(SerialMinimumPollLines, Integer(Config shr 16 and $3FF))) * HalfLineClocks;
  FNextPollAt := Clock + SerialFirstResponseHalfLines * HalfLineClocks;
end;

procedure TGameCubeSerialInterface.CancelPolling;
begin
  FNextPollAt := High(UInt64);
  FPollInterval := 0;
  FPollsLeft := 0;
  FPollingPorts := 0;
end;

procedure TGameCubeSerialInterface.PollUntil(Clock: UInt64);
begin
  while (FPollsLeft <> 0) and (FNextPollAt <= Clock) do
  begin
    Poll(FNextPollAt);
    Dec(FPollsLeft);
    if FPollsLeft = 0 then
      CancelPolling
    else
      Inc(FNextPollAt, FPollInterval);
  end;
end;

procedure TGameCubeSerialInterface.ResetOrigin(Port: Integer);
begin
  // The bongos report zero for their absent sticks, including on an origin request.
  var Center := Byte(128 * Ord(FDevices[Port] <> TGameCubeControllerKind.Bongos));
  FOrigins[Port].StickX := Center;
  FOrigins[Port].StickY := Center;
  FOrigins[Port].CStickX := Center;
  FOrigins[Port].CStickY := Center;
  FOrigins[Port].TriggerL := 0;
  FOrigins[Port].TriggerR := 0;
  FAnalogModes[Port] := 3;
  FOriginComboAt[Port] := 0;
  FOriginPending := FOriginPending or Byte(1 shl Port);
end;

procedure TGameCubeSerialInterface.CaptureOrigin(Port: Integer);
begin
  if FDevices[Port] in [TGameCubeControllerKind.Bongos, TGameCubeControllerKind.DanceMat] then
    Exit;
  if (FDevices[Port] = TGameCubeControllerKind.WaveBird) and not FPads[Port].Connected then
    Exit;
  var Pad := FPads[Port];
  FOrigins[Port].StickX := Pad.StickX;
  FOrigins[Port].StickY := Pad.StickY;
  FOrigins[Port].CStickX := Pad.CStickX;
  FOrigins[Port].CStickY := Pad.CStickY;
  FOrigins[Port].TriggerL := Pad.TriggerL;
  FOrigins[Port].TriggerR := Pad.TriggerR;
end;

procedure TGameCubeSerialInterface.CheckOriginCombo(Port: Integer; Clock: UInt64);
begin
  if FDevices[Port] in [TGameCubeControllerKind.Bongos, TGameCubeControllerKind.DanceMat,
      TGameCubeControllerKind.WaveBird] then
    Exit;
  if FPads[Port].Buttons and $1F00 <> PadOriginCombo then
    FOriginComboAt[Port] := 0
  else if FOriginComboAt[Port] = 0 then
    FOriginComboAt[Port] := Clock + PadOriginComboTicks
  else if Clock >= FOriginComboAt[Port] then
  begin
    CaptureOrigin(Port);
    FOriginPending := FOriginPending or Byte(1 shl Port);
    // Keep the new origin until the buttons are released and held again.
    FOriginComboAt[Port] := High(UInt64);
  end;
end;

function TGameCubeSerialInterface.PadForReport(Port: Integer): TGameCubePadState;
begin
  Result := FPads[Port];
  if (FDevices[Port] = TGameCubeControllerKind.WaveBird) and not Result.Connected then
  begin
    // At signal loss the receiver reports its origin, with all buttons released.
    var Origin := FOrigins[Port];
    Result.Buttons := 0;
    Result.StickX := Origin.StickX;
    Result.StickY := Origin.StickY;
    Result.CStickX := Origin.CStickX;
    Result.CStickY := Origin.CStickY;
    Result.TriggerL := Origin.TriggerL;
    Result.TriggerR := Origin.TriggerR;
  end;
end;

function TGameCubeSerialInterface.WaveBirdIdentity(Port: Integer): Cardinal;
begin
  var Id := Cardinal(FWaveBirdIds[Port]);
  // Two ID bits share the type word, with the remaining eight in the status byte.
  Result := WaveBirdReceiverId or ((Id and $300) shl 14) or ((Id and $FF) shl 8);
  if FWaveBirdReceived and (1 shl Port) <> 0 then
    Result := Result or WaveBirdSignalReceived or WaveBirdOriginValid;
  if FWaveBirdFixed and (1 shl Port) <> 0 then
  begin
    Result := Result or WaveBirdFixedId;
    if FWaveBirdReceived and (1 shl Port) <> 0 then
      Result := Result or WaveBirdActiveState;
  end;
end;

function TGameCubeSerialInterface.PackStick(Port: Integer): Cardinal;
begin
  var Pad := PadForReport(Port);
  case FDevices[Port] of
    TGameCubeControllerKind.Bongos:
      Exit(Cardinal(Pad.Buttons and BongosButtons) shl 16);
    TGameCubeControllerKind.DanceMat:
      Exit((Cardinal(Pad.Buttons and DanceMatButtons) shl 16) or $8080);
  end;
  var Buttons := Pad.Buttons or PadUseOrigin;
  if FOriginPending and (1 shl Port) <> 0 then
    Buttons := Buttons or PadOriginChanged;
  Result := (Cardinal(Buttons) shl 16) or
    (Cardinal(Pad.StickX) shl 8) or Pad.StickY;
end;

function TGameCubeSerialInterface.PackTriggers(Port: Integer): Cardinal;
begin
  var Pad := PadForReport(Port);
  case FDevices[Port] of
    TGameCubeControllerKind.Bongos:
      begin
        Pad.CStickX := 0;
        Pad.CStickY := 0;
        Pad.TriggerL := 0;
      end;
    TGameCubeControllerKind.DanceMat:
      Exit(DanceMatAnalogReport);
  end;
  var Sticks := (Cardinal(Pad.CStickX) shl 24) or (Cardinal(Pad.CStickY) shl 16);
  var NibbleSticks := (Cardinal(Pad.CStickX shr 4) shl 28) or (Cardinal(Pad.CStickY shr 4) shl 24);
  var NibbleTriggers := (Cardinal(Pad.TriggerL shr 4) shl 4) or (Pad.TriggerR shr 4);
  case FAnalogModes[Port] of
    1:
      Result := NibbleSticks or (Cardinal(Pad.TriggerL) shl 16) or (Cardinal(Pad.TriggerR) shl 8);
    2:
      Result := NibbleSticks or (NibbleTriggers shl 16);
    3:
      Result := Sticks or (Cardinal(Pad.TriggerL) shl 8) or Pad.TriggerR;
    4:
      Result := Sticks;
  else
    Result := Sticks or (NibbleTriggers shl 8);
  end;
end;

procedure TGameCubeSerialInterface.ReadKeyboard(Port: Integer; out First, Second: Cardinal);
begin
  var Sequence := FKeyboardSequence[Port];
  var Keys := FKeyboardKeys[Port];
  First := Cardinal(Sequence) shl 24;
  Second := (Cardinal(Keys[0]) shl 24) or (Cardinal(Keys[1]) shl 16) or
    (Cardinal(Keys[2]) shl 8) or (Keys[0] xor Keys[1] xor Keys[2] xor Sequence);
  FKeyboardSequence[Port] := (Sequence + 1) and $F;
end;

procedure TGameCubeSerialInterface.ReadController(Port: Integer; WheelReport: Boolean; Clock: UInt64; out First, Second: Cardinal);
begin
  if WheelReport then
  begin
    var Pad := FPads[Port];
    var Gas := EnsureRange(2 * Max(Integer(Pad.StickY) - 128, 128 - Integer(Pad.CStickY)), 0, 255);
    var Brake := EnsureRange(2 * Max(128 - Integer(Pad.StickY), Integer(Pad.CStickY) - 128), 0, 255);
    First := (Cardinal(Pad.Buttons or PadUseOrigin) shl 16) or WheelPedalsPresent or Pad.StickX;
    Second := (Cardinal(Gas) shl 24) or (Cardinal(Brake) shl 16) or
      (Cardinal(Pad.TriggerL) shl 8) or Pad.TriggerR;
    Exit;
  end;
  CheckOriginCombo(Port, Clock);
  First := PackStick(Port);
  Second := PackTriggers(Port);
end;

procedure TGameCubeSerialInterface.UpdatePad(Port: Integer; const State: TGameCubePadState; Clock: UInt64; Device: TGameCubeControllerKind);
begin
  var KindChanged := FDevices[Port] <> Device;
  var WaveBird := Device = TGameCubeControllerKind.WaveBird;
  var ReceiverMask := Byte(1 shl Port);
  if KindChanged or (not WaveBird and (FPads[Port].Connected <> State.Connected)) then
  begin
    if KindChanged or not State.Connected then
      SetMotor(Port, 0, True, Clock);
    if KindChanged and (FPads[Port].Connected or (FDevices[Port] = TGameCubeControllerKind.WaveBird)) then
    begin
      // An already connected device is replaced. Drop any unread report in the old format.
      var Channel := Port * 3;
      var Mask := Byte($80 shr Port);
      var Shift := 24 - Port * 8;
      FInputLocked := FInputLocked and not Mask;
      FInputWaiting := FInputWaiting and not Mask;
      FPendingInput[Port, 0] := SerialInputError;
      FPendingInput[Port, 1] := 0;
      FRegs[Channel + 1] := SerialInputError;
      FRegs[Channel + 2] := 0;
      FRegs[SerialStatus] := (FRegs[SerialStatus] and not (Cardinal($20) shl Shift)) or
        (SerialNoResponse shl Shift);
      RefreshReady;
    end;
    if KindChanged then
    begin
      FWaveBirdIds[Port] := 0;
      FWaveBirdReceived := FWaveBirdReceived and not ReceiverMask;
      FWaveBirdFixed := FWaveBirdFixed and not ReceiverMask;
    end;
    FDevices[Port] := Device;
    FKeyboardKeys[Port] := Default(TGameCubeKeyboardKeys);
    FKeyboardSequence[Port] := 0;
    ResetOrigin(Port);
  end;
  var PowerOn := WaveBird and State.Connected and (KindChanged or not FPads[Port].Connected);
  FPads[Port] := State;
  if PowerOn then
  begin
    // Keep an ID fixed by the guest. Otherwise each virtual transmitter has a port-local ID.
    if FWaveBirdFixed and ReceiverMask = 0 then
      FWaveBirdIds[Port] := Word($100 + Port);
    FWaveBirdReceived := FWaveBirdReceived or ReceiverMask;
    CaptureOrigin(Port);
    FOriginPending := FOriginPending or ReceiverMask;
  end
  else if WaveBird and not State.Connected and (FWaveBirdFixed and ReceiverMask = 0) then
  begin
    FWaveBirdIds[Port] := 0;
    FWaveBirdReceived := FWaveBirdReceived and not ReceiverMask;
  end;
  if State.Connected and (State.Buttons and $1F00 <> PadOriginCombo) then
    FOriginComboAt[Port] := 0;
end;

procedure TGameCubeSerialInterface.UpdateKeyboard(Port: Integer; const Keys: TGameCubeKeyboardKeys; Clock: UInt64);
begin
  var State := Default(TGameCubePadState);
  State.Connected := True;
  UpdatePad(Port, State, Clock, TGameCubeControllerKind.Keyboard);
  FKeyboardKeys[Port] := Keys;
end;

procedure TGameCubeSerialInterface.ResetMotorSample(Clock: UInt64);
begin
  FMotorClock := Clock;
  FMotorSample := Default(TGameCubeMotorSample);
end;

procedure TGameCubeSerialInterface.AccumulateMotors(Clock: UInt64);
begin
  var Delta := Clock - FMotorClock;
  FMotorClock := Clock;
  Inc(FMotorSample.Elapsed, Delta);
  if FMotors <> 0 then
    for var Port := 0 to 3 do
      if FMotors and (1 shl Port) <> 0 then
      begin
        Inc(FMotorSample.OnTicks[Port], Delta);
        Inc(FMotorSample.StrengthTicks[Port], Delta * FMotorStrength[Port]);
      end;
end;

function TGameCubeSerialInterface.TakeMotorSample(Clock: UInt64): TGameCubeMotorSample;
begin
  AccumulateMotors(Clock);
  Result := FMotorSample;
  Result.Motors := FMotors;
  Move(FMotorStrength, Result.Strength, SizeOf(FMotorStrength));
  ResetMotorSample(Clock);
end;

procedure TGameCubeSerialInterface.SetMotor(Port: Integer; Strength: Byte; HardStop: Boolean; Clock: UInt64);
begin
  if not HardStop and (Strength = FMotorStrength[Port]) then
    Exit;
  AccumulateMotors(Clock);
  var Mask := Byte(1 shl Port);
  FMotors := (FMotors and not Mask) or (Byte(Ord(Strength <> 0)) shl Port);
  FMotorStrength[Port] := Strength;
  if HardStop then
  begin
    FMotorSample.OnTicks[Port] := 0;
    FMotorSample.StrengthTicks[Port] := 0;
    FMotorSample.Stopped := FMotorSample.Stopped or Mask;
  end;
end;

procedure TGameCubeSerialInterface.SendPadCommand(Port: Integer; Command: Cardinal; Polling: Boolean; Clock: UInt64);
begin
  var WaveBird := FDevices[Port] = TGameCubeControllerKind.WaveBird;
  if (not FPads[Port].Connected and not WaveBird) or (FDevices[Port] = TGameCubeControllerKind.Keyboard) then
    Exit;
  case Command shr 16 of
    WheelCommand:
      if FDevices[Port] = TGameCubeControllerKind.SpeedForce then
        case Command and WheelForceMask of
          WheelForceStop:
            SetMotor(Port, 0, True, Clock);
          WheelForceDrive:
            begin
              // Existing host rumble uses an unsigned level. Keep the magnitude of the signed force.
              var Force := Abs(Integer(Command and $1FF) - WheelForceCenter);
              var Strength := (Min(Force, WheelForceCenter) * 255 + WheelForceCenter div 2) div WheelForceCenter;
              SetMotor(Port, Byte(Strength), False, Clock);
            end;
        end;
    $40:
      begin
        if FDevices[Port] in [TGameCubeControllerKind.Pad, TGameCubeControllerKind.SpeedForce] then
        begin
          var Motor := Command and 3;
          SetMotor(Port, Byte(255 * Ord(Motor = 1)), Motor = 2, Clock);
        end;
        if not Polling or WaveBird then
          FAnalogModes[Port] := Byte(Command shr 8 and 7);
      end;
  end;
end;

procedure TGameCubeSerialInterface.RefreshReady;
begin
  if FRegs[SerialStatus] and SerialReady <> 0 then
    FRegs[SerialControl] := FRegs[SerialControl] or SerialPollComplete
  else
    FRegs[SerialControl] := FRegs[SerialControl] and not SerialPollComplete;
end;

procedure TGameCubeSerialInterface.PublishInput(Port: Integer);
begin
  var Channel := Port * 3;
  FRegs[Channel + 1] := FPendingInput[Port, 0];
  FRegs[Channel + 2] := FPendingInput[Port, 1];
  if FRegs[Channel + 1] and SerialInputError = 0 then
    FRegs[SerialStatus] := FRegs[SerialStatus] or (Cardinal($20) shl (24 - Port * 8));
end;

procedure TGameCubeSerialInterface.Poll(Clock: UInt64);
begin
  for var Port := 0 to 3 do
  begin
    var PortMask := Byte($80 shr Port);
    if FPollingPorts and PortMask = 0 then
      Continue;
    var Command := FRegs[Port * 3];
    var Keyboard := FDevices[Port] = TGameCubeControllerKind.Keyboard;
    var WaveBird := FDevices[Port] = TGameCubeControllerKind.WaveBird;
    if (FPads[Port].Connected or WaveBird) and (not Keyboard or (Command shr 16 = KeyboardCommand)) and
      (not WaveBird or (Command shr 16 = $40)) then
    begin
      if Keyboard then
        ReadKeyboard(Port, FPendingInput[Port, 0], FPendingInput[Port, 1])
      else
      begin
        var WheelReport := (FDevices[Port] = TGameCubeControllerKind.SpeedForce) and (Command shr 16 = WheelCommand);
        if WheelReport or WaveBird then
          SendPadCommand(Port, Command, True, Clock);
        ReadController(Port, WheelReport, Clock, FPendingInput[Port, 0], FPendingInput[Port, 1]);
      end;
    end
    else
    begin
      FPendingInput[Port, 0] := FPendingInput[Port, 0] or SerialInputError;
      FRegs[SerialStatus] := FRegs[SerialStatus] or (SerialNoResponse shl (24 - Port * 8));
    end;
    if FInputLocked and PortMask <> 0 then
      FInputWaiting := FInputWaiting or PortMask
    else
      PublishInput(Port);
  end;
  RefreshReady;
end;

procedure TGameCubeSerialInterface.SetTransferError(Flag: Cardinal);
begin
  var Port := Integer(FRegs[SerialControl] shr 1 and 3);
  FRegs[SerialControl] := FRegs[SerialControl] or SerialError;
  FRegs[SerialStatus] := FRegs[SerialStatus] or (Flag shl (24 - Port * 8));
end;

procedure TGameCubeSerialInterface.WriteResponse(const Words: array of Cardinal; Count: Integer);
begin
  var ReadLength := Integer(FRegs[SerialControl] shr 8 and $7F);
  if ReadLength = 0 then
    ReadLength := SizeOf(FBuffer);
  if Count < ReadLength then
    SetTransferError(SerialUnderrun)
  else if Count > ReadLength then
  begin
    SetTransferError(SerialOverrun);
    Count := ReadLength;
  end;
  for var Index := 0 to (Count - 1) div 4 do
  begin
    var Shift := 8 * (4 - Min(4, Count - Index * 4));
    var Mask := High(Cardinal) shl Shift;
    FBuffer[Index] := (FBuffer[Index] and not Mask) or (Words[Index] and Mask);
  end;
end;

procedure TGameCubeSerialInterface.Transfer(Clock: UInt64);
begin
  var Port := Integer(FRegs[SerialControl] shr 1 and 3);
  var Command := FBuffer[0] shr 24;
  var Mask := Byte(1 shl Port);
  var Device := FDevices[Port];
  var Wheel := Device = TGameCubeControllerKind.SpeedForce;
  var WaveBird := Device = TGameCubeControllerKind.WaveBird;
  var WriteLength := FRegs[SerialControl] shr 16 and $7F;
  var HasParameters := (WriteLength = 0) or (WriteLength >= 3);
  // A transfer through communication RAM takes this port out of automatic polling until vblank.
  FPollingPorts := FPollingPorts and not Byte($80 shr Port);
  if FPollingPorts = 0 then
    CancelPolling;
  FRegs[SerialControl] := (FRegs[SerialControl] and not (SerialError or 1)) or SerialTransferComplete;
  if Device = TGameCubeControllerKind.Keyboard then
  begin
    if not FPads[Port].Connected then
      SetTransferError(SerialNoResponse)
    else
      case Command of
        $00:
          WriteResponse([KeyboardDeviceId], 3);
        $FF:
          begin
            FKeyboardSequence[Port] := 0;
            WriteResponse([KeyboardDeviceId], 3);
          end;
        KeyboardCommand:
          if HasParameters then
          begin
            var First, Second: Cardinal;
            ReadKeyboard(Port, First, Second);
            WriteResponse([First, Second], 8);
          end
          else
            SetTransferError(SerialNoResponse);
      else
        SetTransferError(SerialNoResponse);
      end;
    Exit;
  end;
  if (FPads[Port].Connected or WaveBird) and
    ((Command in [$00, $41, $FF]) or ((Command in [$40, $42, $43]) and (not WaveBird or HasParameters)) or
    ((Command = WheelCommand) and Wheel and HasParameters) or
    ((Command in [WaveBirdProbeCommand, WaveBirdFixCommand]) and WaveBird and HasParameters)) then
  begin
    case Command of
      $00, $FF:
        begin
          if (Command = $FF) and not WaveBird then
          begin
            SetMotor(Port, 0, True, Clock);
            ResetOrigin(Port);
          end;
          case Device of
            TGameCubeControllerKind.SpeedForce:
              WriteResponse([WheelDeviceId], 3);
            TGameCubeControllerKind.Bongos:
              WriteResponse([$09000000], 3);
            TGameCubeControllerKind.DanceMat:
              WriteResponse([DanceMatDeviceId], 3);
            TGameCubeControllerKind.WaveBird:
              WriteResponse([WaveBirdIdentity(Port)], 3);
          else
            var Status := Cardinal(FAnalogModes[Port]);
            if FMotors and Mask <> 0 then
              Status := Status or $08;
            if FOriginPending and Mask <> 0 then
              Status := Status or $20;
            WriteResponse([$09000000 or (Status shl 8)], 3);
          end;
        end;
      $40, WheelCommand:
        begin
          if HasParameters then
            SendPadCommand(Port, FBuffer[0] shr 8, False, Clock);
          var First, Second: Cardinal;
          ReadController(Port, Command = WheelCommand, Clock, First, Second);
          WriteResponse([First, Second], 8);
        end;
      $41, $42:
        begin
          if (Command = $42) and not WaveBird then
            CaptureOrigin(Port);
          FOriginPending := FOriginPending and not Mask;
          var Origin := FOrigins[Port];
          var Stick := (PackStick(Port) and $FFFF0000) or
            (Cardinal(Origin.StickX) shl 8) or Origin.StickY;
          var Analog := (Cardinal(Origin.CStickX) shl 24) or (Cardinal(Origin.CStickY) shl 16) or
            (Cardinal(Origin.TriggerL) shl 8) or Origin.TriggerR;
          WriteResponse([Stick, Analog, 0], 10);
        end;
      $43:
        begin
          CheckOriginCombo(Port, Clock);
          var Pad := PadForReport(Port);
          var Analog := (Cardinal(Pad.CStickX) shl 24) or (Cardinal(Pad.CStickY) shl 16) or
            (Cardinal(Pad.TriggerL) shl 8) or Pad.TriggerR;
          case Device of
            TGameCubeControllerKind.Bongos:
              Analog := Pad.TriggerR;
            TGameCubeControllerKind.DanceMat:
              Analog := DanceMatAnalogReport;
          end;
          WriteResponse([PackStick(Port), Analog, 0], 10);
        end;
      WaveBirdProbeCommand:
        if FWaveBirdReceived and Mask = 0 then
          WriteResponse([0, 0], 8)
        else
          SetTransferError(SerialNoResponse);
      WaveBirdFixCommand:
        begin
          var Id := FBuffer[0] shr 8;
          FWaveBirdIds[Port] := Word(((Id shr 6) and $300) or (Id and $FF));
          FWaveBirdFixed := FWaveBirdFixed or Mask;
          WriteResponse([WaveBirdIdentity(Port)], 3);
        end;
    end;
  end
  else
    SetTransferError(SerialNoResponse);
end;

function TGameCubeSerialInterface.ReadReg(Offset: Cardinal): Cardinal;
begin
  if Offset >= $80 then
    Exit(FBuffer[(Offset - $80) shr 2]);
  if Offset >= $40 then
    Exit(0);
  var Reg := Offset shr 2;
  Result := FRegs[Reg];
  if (Reg < SerialPoll) and (Reg mod 3 <> 0) then
  begin
    var Port := Reg div 3;
    var PortMask := Byte($80 shr Port);
    var Shift := 24 - Port * 8;
    FRegs[SerialStatus] := FRegs[SerialStatus] and not (Cardinal($20) shl Shift);
    if Reg mod 3 = 1 then
    begin
      FInputLocked := FInputLocked or PortMask;
      if FRegs[SerialStatus] and (Cardinal($0F) shl Shift) <> 0 then
        Result := Result or SerialInputErrorLatched;
    end
    else
    begin
      FInputLocked := FInputLocked and not PortMask;
      if FInputWaiting and PortMask <> 0 then
      begin
        FInputWaiting := FInputWaiting and not PortMask;
        PublishInput(Port);
      end;
    end;
    RefreshReady;
  end;
end;

procedure TGameCubeSerialInterface.WriteReg(Offset, Value: Cardinal; Clock: UInt64);
begin
  if Offset >= $80 then
  begin
    FBuffer[(Offset - $80) shr 2] := Value;
    Exit;
  end;
  if Offset >= $40 then
    Exit;
  var Reg := Offset shr 2;
  case Reg of
    SerialControl:
      begin
        var Status := FRegs[Reg] and (SerialTransferComplete or SerialPollComplete or SerialError);
        Status := Status and not (Value and SerialTransferComplete);
        FRegs[Reg] := Status or (Value and $487F7F07);
        if Value and 1 <> 0 then
          Transfer(Clock);
      end;
    SerialStatus:
      begin
        FRegs[Reg] := FRegs[Reg] and not (Value and $0F0F0F0F);
        if Value and SerialSendCommands <> 0 then
        begin
          for var Port := 0 to 3 do
            SendPadCommand(Port, FRegs[Port * 3], FRegs[SerialPoll] and ($80 shr Port) <> 0, Clock);
          FRegs[Reg] := FRegs[Reg] and not Cardinal(SerialWritePending);
        end;
      end;
    SerialPoll:
      begin
        FRegs[Reg] := Value and $03FFFFFF;
        FPollingPorts := FPollingPorts and Byte(Value and SerialPollPorts);
        if FPollingPorts = 0 then
          CancelPolling;
      end;
  else
    if (Reg < SerialPoll) and (Reg mod 3 = 0) then
    begin
      FRegs[Reg] := Value and $00FFFFFF;
      FRegs[SerialStatus] := FRegs[SerialStatus] or (Cardinal($10) shl (24 - (Reg div 3) * 8));
    end;
  end;
end;

function TGameCubeSerialInterface.InterruptPending: Boolean;
begin
  Result := (FRegs[SerialControl] and (SerialTransferComplete or SerialTransferInterrupt) =
    (SerialTransferComplete or SerialTransferInterrupt)) or
    (FRegs[SerialControl] and (SerialPollComplete or SerialPollInterrupt) =
    (SerialPollComplete or SerialPollInterrupt));
end;

procedure TGameCubeDiscInterface.SerializeState(State: TStateArchive);
begin
  State.Field(FRegs, SizeOf(FRegs));
  State.Field(FError, SizeOf(FError));
  State.Field(FCommand, SizeOf(FCommand));
  State.Field(FCommandDeadline, SizeOf(FCommandDeadline));
  State.Field(FStreamEnabled, SizeOf(FStreamEnabled));
  State.Field(FStreaming, SizeOf(FStreaming));
  State.Field(FStopAtEnd, SizeOf(FStopAtEnd));
  State.Field(FStreamStart, SizeOf(FStreamStart));
  State.Field(FQueuedStart, SizeOf(FQueuedStart));
  State.Field(FStreamPosition, SizeOf(FStreamPosition));
  State.Field(FStreamLength, SizeOf(FStreamLength));
  State.Field(FQueuedLength, SizeOf(FQueuedLength));
  State.Field(FStreamSample, SizeOf(FStreamSample));
  State.Field(FStreamBlock, SizeOf(FStreamBlock));
  State.Field(FLastSample, SizeOf(FLastSample));
  State.Field(FPreviousSample, SizeOf(FPreviousSample));
  if State.Loading then
  begin
    FStreamCacheSize := 0;
    if (FStreamSample < 0) or (FStreamSample > DiscStreamBlockSamples) then
      raise EReadError.Create('Invalid GameCube drive snapshot state.');
  end;
end;

procedure TGameCubeSerialInterface.SerializeState(State: TStateArchive);
begin
  State.Field(FRegs, SizeOf(FRegs));
  State.Field(FBuffer, SizeOf(FBuffer));
  State.Field(FPads, SizeOf(FPads));
  if State.Loading and ((State.Version = 1) or (State.Version = 2)) then
  begin
    for var Port := Low(FPads) to High(FPads) do
      ResetOrigin(Port);
    FOriginPending := 0;
  end;
  if State.Version = 1 then
  begin
    if State.Loading then
      FMotors := 0;
  end
  else
  begin
    State.Field(FAnalogModes, SizeOf(FAnalogModes));
    State.Field(FMotors, SizeOf(FMotors));
  end;
  if (State.Version = 0) or (State.Version >= 3) then
  begin
    State.Field(FOrigins, SizeOf(FOrigins));
    State.Field(FOriginComboAt, SizeOf(FOriginComboAt));
    State.Field(FOriginPending, SizeOf(FOriginPending));
  end;
  if (State.Version = 0) or (State.Version >= 4) then
  begin
    State.Field(FNextPollAt, SizeOf(FNextPollAt));
    State.Field(FPollInterval, SizeOf(FPollInterval));
    State.Field(FPollsLeft, SizeOf(FPollsLeft));
    State.Field(FPollingPorts, SizeOf(FPollingPorts));
    State.Field(FPendingInput, SizeOf(FPendingInput));
    State.Field(FInputLocked, SizeOf(FInputLocked));
    State.Field(FInputWaiting, SizeOf(FInputWaiting));
  end
  else if State.Loading then
  begin
    CancelPolling;
    FInputLocked := 0;
    FInputWaiting := 0;
    for var Port := Low(FPads) to High(FPads) do
    begin
      FPendingInput[Port, 0] := FRegs[Port * 3 + 1];
      FPendingInput[Port, 1] := FRegs[Port * 3 + 2];
    end;
  end;
  if (State.Version = 0) or (State.Version >= 5) then
  begin
    State.Field(FDevices, SizeOf(FDevices));
    State.Field(FMotorStrength, SizeOf(FMotorStrength));
    if State.Loading then
      for var Port := Low(FDevices) to High(FDevices) do
        if (Ord(FDevices[Port]) > Ord(High(TGameCubeControllerKind))) or
          ((FDevices[Port] = TGameCubeControllerKind.Keyboard) and (State.Version in [5..8])) or
          ((FDevices[Port] = TGameCubeControllerKind.WaveBird) and (State.Version in [5..9])) or
          ((FMotorStrength[Port] <> 0) <> (FMotors and (1 shl Port) <> 0)) or
          ((FMotorStrength[Port] <> 0) and
          (FDevices[Port] in [TGameCubeControllerKind.Bongos, TGameCubeControllerKind.DanceMat,
            TGameCubeControllerKind.Keyboard, TGameCubeControllerKind.WaveBird])) then
          raise EReadError.Create('Invalid GameCube controller state.');
  end
  else if State.Loading then
    for var Port := Low(FDevices) to High(FDevices) do
    begin
      FDevices[Port] := TGameCubeControllerKind.Pad;
      FMotorStrength[Port] := Byte(255 * Ord(FMotors and (1 shl Port) <> 0));
    end;
  if (State.Version = 0) or (State.Version >= 9) then
  begin
    State.Field(FKeyboardKeys, SizeOf(FKeyboardKeys));
    State.Field(FKeyboardSequence, SizeOf(FKeyboardSequence));
    if State.Loading then
      for var Sequence in FKeyboardSequence do
        if Sequence > $F then
          raise EReadError.Create('Invalid GameCube keyboard sequence.');
  end
  else if State.Loading then
  begin
    FillChar(FKeyboardKeys, SizeOf(FKeyboardKeys), 0);
    FillChar(FKeyboardSequence, SizeOf(FKeyboardSequence), 0);
  end;
  if (State.Version = 0) or (State.Version >= 10) then
  begin
    State.Field(FWaveBirdIds, SizeOf(FWaveBirdIds));
    State.Field(FWaveBirdReceived, SizeOf(FWaveBirdReceived));
    State.Field(FWaveBirdFixed, SizeOf(FWaveBirdFixed));
    if State.Loading then
    begin
      var Flags := FWaveBirdReceived or FWaveBirdFixed;
      if Flags and $F0 <> 0 then
        raise EReadError.Create('Invalid GameCube WaveBird receiver state.');
      for var Port := Low(FDevices) to High(FDevices) do
        if (FWaveBirdIds[Port] > WaveBirdMaxId) or
          ((FDevices[Port] <> TGameCubeControllerKind.WaveBird) and
          ((FWaveBirdIds[Port] <> 0) or (Flags and (1 shl Port) <> 0))) then
          raise EReadError.Create('Invalid GameCube WaveBird receiver state.');
    end;
  end
  else if State.Loading then
  begin
    FillChar(FWaveBirdIds, SizeOf(FWaveBirdIds), 0);
    FWaveBirdReceived := 0;
    FWaveBirdFixed := 0;
  end;
end;

end.

